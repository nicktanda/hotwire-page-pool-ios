import WebKit
import XCTest

@testable import HotwirePagePool

final class AppPageMessagesTests: SiteTestCase {
    func testThePagesOwnDocumentOnTheAppsOriginIsHeard() {
        XCTAssertTrue(AppPageMessages.fromTheAppsPage(mainFrame: true, scheme: "https", host: "app.example.com", port: 0))
        XCTAssertTrue(AppPageMessages.fromTheAppsPage(mainFrame: true, scheme: "https", host: "app.example.com", port: 443))
    }

    func testAnotherOriginIsNotHeard() {
        XCTAssertFalse(AppPageMessages.fromTheAppsPage(mainFrame: true, scheme: "https", host: "other.example.com", port: 0))
        XCTAssertFalse(AppPageMessages.fromTheAppsPage(mainFrame: true, scheme: "https", host: "app.example.com", port: 8443))
    }

    func testAMessageFromTheWrongPlaceNeverReachesTheCallItWraps() {
        let messages = AppPageMessages(NothingHandler())
        var reached: [String] = []
        let senders: [(String, Bool, String, String, Int)] = [
            ("the page", true, "https", "app.example.com", 0),
            ("a frame inside it", false, "https", "app.example.com", 0),
            ("a sign-in provider", true, "https", "accounts.example.com", 0),
            ("the app's site over http", true, "http", "app.example.com", 0),
            ("the app's host on another port", true, "https", "app.example.com", 8443)
        ]

        for (sender, mainFrame, scheme, host, port) in senders {
            messages.pass(mainFrame: mainFrame, scheme: scheme, host: host, port: port) { reached.append(sender) }
        }

        XCTAssertEqual(reached, ["the page"])
    }

    func testAnAppOnANonDefaultPortHearsOnlyThatPort() {
        PagePoolSettings.trustOrigin(of: URL(string: "http://localhost:3000/app/home")!)

        XCTAssertTrue(AppPageMessages.fromTheAppsPage(mainFrame: true, scheme: "http", host: "localhost", port: 3000))
        XCTAssertFalse(AppPageMessages.fromTheAppsPage(mainFrame: true, scheme: "http", host: "localhost", port: 0))
        XCTAssertFalse(AppPageMessages.fromTheAppsPage(mainFrame: true, scheme: "http", host: "localhost", port: 3001))
    }

    func testNothingIsHeardBeforeTheAppTrustsAnOrigin() {
        PagePoolSettings.reset()

        XCTAssertFalse(AppPageMessages.fromTheAppsPage(mainFrame: true, scheme: "https", host: "app.example.com", port: 0))
    }
}

private final class NothingHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {}
}
