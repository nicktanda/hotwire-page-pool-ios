import HotwireNative
import WebKit
import XCTest

@testable import HotwirePagePool

final class PageWebViewSetupTests: SiteTestCase {
    /// Records what is added to a web view, in place of its WKUserContentController.
    private final class Registry: MessageHandlerRegistry {
        private(set) var forTheAppsPage: [String] = []
        private(set) var anyFrame: [String] = []
        private(set) var scripts: [WKUserScript] = []

        func add(_ scriptMessageHandler: WKScriptMessageHandler, name: String) { anyFrame.append(name) }
        func addForTheAppsPage(_ handler: WKScriptMessageHandler, name: String) { forTheAppsPage.append(name) }
        func addUserScript(_ userScript: WKUserScript) { scripts.append(userScript) }
    }

    private func installed(fromPopUp: Bool = false) -> Registry {
        let registry = Registry()
        let navigator = TestNavigator.make()
        let pool = PagePool(main: navigator)
        PageWebViewSetup.install(into: registry, navigator: navigator, pool: pool, pageName: PagePool.mainNavigatorName, fromPopUp: fromPopUp)
        return registry
    }

    func testEachPageHasOnlyThePoolsOwnHandlerWhichChecksEachMessageItself() {
        let registry = installed()

        XCTAssertEqual(registry.anyFrame, [PagePoolMessageHandler.name])
        XCTAssertEqual(registry.forTheAppsPage, [])
    }

    func testEveryHandlerThePoolsScriptsPostToIsHeard() throws {
        let registry = installed()
        let added = Set(registry.forTheAppsPage + registry.anyFrame)
        let posting = try NSRegularExpression(pattern: #"messageHandlers\.(\w+)"#)

        for script in registry.scripts.map(\.source) {
            for match in posting.matches(in: script, range: NSRange(script.startIndex..., in: script)) {
                let name = (script as NSString).substring(with: match.range(at: 1))
                XCTAssertTrue(added.contains(name), "nothing hears \(name)")
            }
        }
    }

    func testEveryScriptThePoolNeedsIsInThePackage() {
        for script in PageWebViewSetup.scripts {
            XCTAssertFalse(PageWebViewSetup.source(of: script.name)?.isEmpty ?? true, "\(script.name).js is missing")
        }
    }

    func testThePageLearnsTheAppsOriginBeforeThePoolsScriptsRun() {
        let registry = installed()

        XCTAssertEqual(registry.scripts.count, PageWebViewSetup.scripts.count + 1)
        XCTAssertEqual(registry.scripts.first?.source, PageScripts.appOrigin)
        XCTAssertEqual(registry.scripts.first?.injectionTime, .atDocumentStart)
        XCTAssertEqual(registry.scripts.dropFirst().map(\.injectionTime), PageWebViewSetup.scripts.map(\.injectionTime))
        XCTAssertTrue(registry.scripts.allSatisfy(\.isForMainFrameOnly))
    }

    func testTheBridgeComesFirstAndTheVisitsScriptLast() {
        XCTAssertEqual(PageWebViewSetup.scripts.map(\.name), ["page-pool-bridge", "page-pool", "page-pool-navigation", "page-pool-visits"])
        XCTAssertEqual(PageWebViewSetup.scripts.last?.injectionTime, .atDocumentEnd)
    }
}
