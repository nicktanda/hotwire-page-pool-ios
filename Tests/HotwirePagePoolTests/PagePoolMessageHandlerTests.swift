import WebKit
import XCTest

@testable import HotwirePagePool

/// What a page may ask of the pool through its message handler, tested against a fake pool so only the handler's own rules are checked.
final class PagePoolMessageHandlerTests: SiteTestCase {
    private let calendar = "https://app.example.com/app/schedules/me"

    private final class FakeControls: PagePoolControls {
        var switchedOn = true
        var hasPendingLoad = false
        var current = "main"
        var leftForALoad: String?
        private(set) var navigated: [URL] = []
        private(set) var backsFrom: [String] = []
        private(set) var cancels = 0
        private(set) var loaded: [(name: String, owner: String, keep: Bool, enabled: Bool)] = []
        private(set) var failures: [(name: String, url: String)] = []
        private(set) var typing: [(name: String, typing: Bool)] = []
        private(set) var reports: [String] = []

        func isCurrent(_ name: String) -> Bool { name == current }
        func leftScreenForALoad(_ name: String) -> Bool { name == leftForALoad }
        func navigate(_ url: URL) { navigated.append(url) }
        func backFrom(_ name: String) { backsFrom.append(name) }
        func cancelLoad() { cancels += 1 }
        func onPageLoaded(_ name: String, owner: String, keep: Bool, enabled: Bool) { loaded.append((name, owner, keep, enabled)) }
        func onLoaded(_ name: String, url: String) { reports.append("loaded \(name) \(url)") }
        func onDocumentStarted(_ name: String) { reports.append("started \(name)") }
        func onLoadFailed(_ name: String, url: String, inPage: Bool) { failures.append((name, url)) }
        func onPageInvalidated(_ name: String, url: String) { reports.append("invalidated \(name) \(url)") }
        func onRefreshingInPlace(_ name: String) { reports.append("refreshing \(name)") }
        func onRefreshEnded(_ name: String) { reports.append("refresh ended \(name)") }
        func onTyping(_ name: String, typing: Bool) { self.typing.append((name, typing)) }
        private(set) var settled: [String] = []
        func onPageSettled(_ name: String, settled: Bool) { self.settled.append("\(name) \(settled)") }
        func onDataChanged(_ name: String) { reports.append("changed \(name)") }
        func onLookChanged(_ name: String) { reports.append("look changed \(name)") }
        func reloadPage(_ name: String) { reports.append("reload \(name)") }
        private(set) var preloadLists: [String] = []
        func onPreloadsListed(_ name: String, paths: String) { preloadLists.append("\(name) \(paths)") }
    }

    private var pool: FakeControls!

    override func setUp() {
        super.setUp()
        pool = FakeControls()
    }

    /// `fromTheAppsPage` is false for a frame inside the page or another site the page was sent to; see `AppPageMessages.fromTheAppsPage`.
    private func deliver(_ body: [String: Any], from page: String = "main", fromTheAppsPage: Bool = true, popUp: Bool = false) {
        PagePoolMessageHandler(pool: pool, pageName: page, fromPopUp: popUp)
            .receive(body, fromTheAppsPage: fromTheAppsPage)
    }

    // MARK: - Who is heard

    func testAFrameInsideThePageOrAnotherSiteThePageWasSentToIsNotHeard() {
        deliver(["action": "pageLoaded", "owner": "someone-else", "keep": true, "enabled": false], fromTheAppsPage: false)
        deliver(["action": "loaded", "url": calendar], fromTheAppsPage: false)
        deliver(["action": "navigate", "url": calendar], fromTheAppsPage: false)
        deliver(["action": "back"], fromTheAppsPage: false)

        XCTAssertTrue(pool.loaded.isEmpty)
        XCTAssertEqual(pool.reports, [])
        XCTAssertEqual(pool.navigated, [])
        XCTAssertEqual(pool.backsFrom, [])
    }

    func testOnlyTheAppsOwnOriginIsHeard() {
        XCTAssertTrue(isAppSite(scheme: "https", host: "app.example.com", port: 0))
        XCTAssertTrue(isAppSite(scheme: "https", host: "app.example.com", port: 443))
        XCTAssertFalse(isAppSite(scheme: "https", host: "other.example.com", port: 0))
        XCTAssertFalse(isAppSite(scheme: "https", host: "app.example.com", port: 8443))
        XCTAssertFalse(isAppSite(scheme: "http", host: "app.example.com", port: 0))
        XCTAssertFalse(isAppSite(scheme: "https", host: "accounts.google.com", port: 0))
        XCTAssertFalse(isAppSite(scheme: "https", host: "app.example.com.example.com", port: 0))
    }

    func testAPopUpScreensWebViewIsNotThePage() {
        deliver(["action": "loaded", "url": calendar], popUp: true)
        deliver(["action": "pageLoaded", "owner": "owner-a", "keep": false, "enabled": true], popUp: true)

        XCTAssertEqual(pool.reports, [])
        XCTAssertTrue(pool.loaded.isEmpty)
    }

    // MARK: - The site's settings

    func testTheAppsPageConfiguresThePool() {
        deliver(["action": "configure", "json": #"{"scope":"/portal/","sparePath":"/portal/spare"}"#])

        XCTAssertEqual(PagePoolSettings.site.scope, "/portal/")
        XCTAssertEqual(PagePoolSettings.spareURL()?.absoluteString, "https://app.example.com/portal/spare")
    }

    func testAFrameOrAnotherOriginCantConfigureThePool() {
        deliver(["action": "configure", "json": #"{"scope":"/portal/"}"#], fromTheAppsPage: false)

        XCTAssertEqual(PagePoolSettings.site.scope, "/app/")
    }

    func testAPopUpScreenCantConfigureThePool() {
        deliver(["action": "configure", "json": #"{"scope":"/portal/"}"#], popUp: true)

        XCTAssertEqual(PagePoolSettings.site.scope, "/app/")
    }

    func testAConfigureWithoutSettingsChangesNothing() {
        deliver(["action": "configure"])
        deliver(["action": "configure", "json": ["scope": "/portal/"]])

        XCTAssertEqual(PagePoolSettings.site.scope, "/app/")
    }

    // MARK: - Visits

    func testThePageOnScreenHandsItsVisitsToThePool() {
        deliver(["action": "navigate", "url": calendar])

        XCTAssertEqual(pool.navigated, [URL(string: calendar)!])
    }

    func testAVisitToASiteTheAppDoesNotBelongToIsLeftAlone() {
        deliver(["action": "navigate", "url": "https://evil.example.com/app/inbox"])
        deliver(["action": "navigate", "url": "http://app.example.com/app/inbox"])

        XCTAssertEqual(pool.navigated, [])
    }

    func testAVisitIsDroppedIfItsPageLeftTheScreenBeforeItArrivedAndThatIsReported() {
        var reported: [String] = []
        let previous = PagePoolEvents.problems
        PagePoolEvents.problems = { kind, line in if kind == .fallback { reported.append(line) } }
        defer { PagePoolEvents.problems = previous }

        deliver(["action": "navigate", "url": calendar], from: "page-0")

        XCTAssertEqual(pool.navigated, [])
        XCTAssertEqual(reported, ["visit dropped, its page left the screen page=page-0 url=\(calendar)"])
    }

    func testAVisitStillRunsIfItsPageOnlyLeftTheScreenBecauseAPageLoadingBehindCameForward() {
        pool.current = "page-0"
        pool.leftForALoad = "main"

        deliver(["action": "navigate", "url": calendar])

        XCTAssertEqual(pool.navigated.count, 1)
    }

    func testWithThePoolSwitchedOffVisitsAndBackStayInThePageWhateverItsDocumentStillSays() {
        pool.switchedOn = false

        deliver(["action": "navigate", "url": calendar])
        deliver(["action": "back"])
        deliver(["action": "cancelLoad"])

        XCTAssertEqual(pool.navigated, [])
        XCTAssertEqual(pool.backsFrom, [])
    }

    // MARK: - Back

    func testBackAndCancellingALoadAreLeftToThePoolToDecideAsThingsStandNow() {
        deliver(["action": "back"])
        deliver(["action": "cancelLoad"])

        XCTAssertEqual(pool.backsFrom, ["main", "main"])
    }

    func testABackStillRunsIfAnotherPageCameForwardForALoadMeanwhile() {
        pool.current = "page-0"
        pool.leftForALoad = "main"

        deliver(["action": "back"])

        XCTAssertEqual(pool.backsFrom, ["main"])
    }

    func testAPageOutOfSightCannotGoBack() {
        deliver(["action": "back"], from: "page-0")

        XCTAssertEqual(pool.backsFrom, [])
    }

    // MARK: - Moving on within the page

    func testMovingOnWithinThePageAbandonsAPageLoadingBehind() {
        pool.hasPendingLoad = true

        deliver(["action": "abandonLoad"])

        XCTAssertEqual(pool.cancels, 1)
        XCTAssertEqual(pool.backsFrom, [], "moving on is not a back")
    }

    func testMovingOnWithinThePageAfterALoadFinishedChangesNothing() {
        deliver(["action": "abandonLoad"])

        XCTAssertEqual(pool.cancels, 0)
    }

    func testWithThePoolSwitchedOffMovingOnWithinThePageAbandonsNothing() {
        pool.hasPendingLoad = true
        pool.switchedOn = false

        deliver(["action": "abandonLoad"])

        XCTAssertEqual(pool.cancels, 0)
    }

    func testAPageOutOfSightCannotAbandonTheLoadThePageOnScreenStarted() {
        pool.hasPendingLoad = true

        deliver(["action": "abandonLoad"], from: "page-0")

        XCTAssertEqual(pool.cancels, 0)
    }

    // MARK: - What the page says about itself

    func testAPageReportsItsMarkersSayingWhichPageItIs() {
        deliver(["action": "pageLoaded", "owner": "owner-a", "keep": false, "enabled": true], from: "page-0")

        XCTAssertEqual(pool.loaded.map(\.name), ["page-0"])
        XCTAssertEqual(pool.loaded.first?.keep, false)
        XCTAssertEqual(pool.loaded.first?.enabled, true)
    }

    func testAPageWithoutTheSwitchMarkerReportsThePoolOff() {
        deliver(["action": "pageLoaded", "owner": "owner-a", "keep": true])

        XCTAssertEqual(pool.loaded.first?.enabled, false)
    }

    func testAnAppPageWithoutTheSessionMarkersReportsNobodysSessionWithThePoolOff() {
        deliver(["action": "pageLoaded", "owner": "", "keep": true, "enabled": false])

        XCTAssertEqual(pool.loaded.count, 1)
        XCTAssertEqual(pool.loaded.first?.owner, "")
        XCTAssertEqual(pool.loaded.first?.enabled, false)
    }

    func testAPageSaysWhenItHoldsTypingTheUserHasntSent() {
        deliver(["action": "typing", "typing": true], from: "page-0")

        XCTAssertEqual(pool.typing.map(\.name), ["page-0"])
        XCTAssertEqual(pool.typing.first?.typing, true)
    }

    func testEachReportSaysWhichPageItIs() {
        deliver(["action": "started"], from: "page-1")
        deliver(["action": "loaded", "url": calendar], from: "page-1")
        deliver(["action": "refreshingInPlace"], from: "page-1")
        deliver(["action": "refreshEnded"], from: "page-1")
        deliver(["action": "dataChanged"], from: "page-1")
        deliver(["action": "lookChanged"], from: "page-1")
        deliver(["action": "reloadPage"], from: "page-1")

        XCTAssertEqual(pool.reports, [
            "started page-1",
            "loaded page-1 \(calendar)",
            "refreshing page-1",
            "refresh ended page-1",
            "changed page-1",
            "look changed page-1",
            "reload page-1"
        ])
    }

    func testAnyPageSayingItHasFinishedLoadingOrStartedAgainIsPassedToThePool() {
        deliver(["action": "pageSettled", "settled": true], from: "page-0")
        deliver(["action": "pageSettled", "settled": false], from: "page-0")

        XCTAssertEqual(pool.settled, ["page-0 true", "page-0 false"])
    }

    func testWhereThePageLandedIsOnlyHeardForTheAppsOwnSites() {
        deliver(["action": "loaded", "url": "https://evil.example.com/app/inbox"], from: "page-1")
        deliver(["action": "loaded", "url": "http://app.example.com/app/inbox"], from: "page-1")

        XCTAssertEqual(pool.reports, [])
    }

    func testAPageHandingTheAppTurbosReloadIsStillHeardIfThePoolSwitchedOffAfterThePageWasToldYes() {
        pool.switchedOn = false

        deliver(["action": "pageInvalidated", "url": calendar])

        XCTAssertEqual(pool.reports, ["invalidated main \(calendar)"])
    }

    func testWithThePoolSwitchedOffAPageAskingToBeLoadedAgainIsStillPassedOnAsTheSiteMayHaveRestedItsLiveUpdates() {
        pool.switchedOn = false

        deliver(["action": "reloadPage"])

        XCTAssertEqual(pool.reports, ["reload main"])
    }

    func testAFailedVisitIsReportedWithTheAddressThatFailedOnlyForTheAppsOwnSites() {
        deliver(["action": "failed", "url": calendar])
        deliver(["action": "failed", "url": "https://evil.example.com/app"])

        XCTAssertEqual(pool.failures.map(\.url), [calendar])
    }

    // MARK: - Reloads Turbo asks for

    func testTurboAskingForAFullReloadIsPassedOnWithThePageTurboMeantOnlyForTheAppsOwnSites() {
        deliver(["action": "pageInvalidated", "url": calendar], from: "page-0")
        deliver(["action": "pageInvalidated", "url": "https://evil.example.com/app/inbox"], from: "page-0")

        XCTAssertEqual(pool.reports, ["invalidated page-0 \(calendar)"])
    }

    // MARK: - Pages to load while quiet

    func testThePageOnScreenListsThePagesToLoadWhileTheAppIsQuiet() {
        deliver(["action": "preload", "paths": "/app/overview /app/inbox"])

        XCTAssertEqual(pool.preloadLists, ["main /app/overview /app/inbox"])
    }

    func testAPageOutOfSightOrWithThePoolOffListsNothing() {
        deliver(["action": "preload", "paths": "/app/overview"], from: "page-0")
        pool.switchedOn = false
        deliver(["action": "preload", "paths": "/app/overview"])

        XCTAssertEqual(pool.preloadLists, [])
    }
}
