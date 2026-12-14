import HotwireNative
import WebKit
import XCTest

@testable import HotwirePagePool

/// Runs without the spare, so nothing starts out of sight unless a test asks.
final class PagePoolResilienceTests: PagePoolTestCase {
    override func setUp() {
        super.setUp()
        pool.state.capacity = 4
    }

    private let shownScript = "window.__pagePoolShown && window.__pagePoolShown(false)"

    private func checkedAfterComingBack(_ hostId: Int = PagePool.mainHostId) -> Bool {
        spy(hostId)?.evaluated.contains { $0.contains("__pagePoolShown") } ?? false
    }

    func testBackAfterAWhileAwayThePageOnScreenChecksWhetherItIsOutOfDate() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter

        pool.onWillEnterForeground()

        assertEventually("the page on screen to check") {
            self.spy(PagePool.mainHostId)?.evaluated.contains("window.__pagePoolShown && window.__pagePoolShown(false)") ?? false
        }
    }

    func testBackAfterAWhileAwayForANotificationThePageOnScreenIsLeftAloneWhileTheNotificationsPageLoads() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter

        pool.onWillEnterForeground()
        pool.navigateFresh(inbox)
        drainMainQueue(for: PagePoolRules.returnCheckDelay + 0.3)

        XCTAssertFalse(spy(PagePool.mainHostId)?.evaluated.contains { $0.contains("__pagePoolShown") } ?? false)
    }

    func testWithThePoolOffThePageOnScreenIsLeftAloneAfterAWhileAway() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter

        pool.onWillEnterForeground()
        drainMainQueue(for: PagePoolRules.returnCheckDelay + 0.3)

        XCTAssertFalse(checkedAfterComingBack(), "with the pool off, the app behaves as it did before the pool")
    }

    func testANotificationOrLinkHandedOverWhileAwayLeavesThePageOnScreenAlone() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter

        pool.onOpenedFromOutside()
        pool.onWillEnterForeground()
        drainMainQueue(for: PagePoolRules.returnCheckDelay + 0.3)

        XCTAssertFalse(checkedAfterComingBack())
    }

    func testANotificationOrLinkHandedOverJustAfterComingBackLeavesThePageOnScreenAlone() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter

        pool.onWillEnterForeground()
        pool.onOpenedFromOutside()
        drainMainQueue(for: PagePoolRules.returnCheckDelay + 0.3)

        XCTAssertFalse(checkedAfterComingBack())
    }

    func testALinkFromBeforeTheAppLastLeftDoesntStopTheCheckNextTime() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        pool.onOpenedFromOutside()
        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter

        pool.onWillEnterForeground()

        assertEventually("the page on screen to check") { self.spy(PagePool.mainHostId)?.evaluated.contains(self.shownScript) ?? false }
    }

    func testWithThePoolOffAsAfterAFaultThePageOnScreenAskingToBeLoadedAgainIsLoadedAgainThroughHotwireSoItCatchesUp() {
        recordFromHere()

        pool.reloadPage(PagePool.mainNavigatorName)
        XCTAssertTrue(recorded.contains { $0.hasPrefix("reload with the pool off") }, "\(recorded)")

        switchOn()
        pool.reloadPage(PagePool.mainNavigatorName)
        XCTAssertTrue(recorded.contains { $0.hasPrefix("reload page=") }, "with the pool on, through the pool \(recorded)")
    }

    func testWithThePoolOffAPageThatHandedTheAppTurbosReloadJustBeforeIsStillLoadedAgainSoItDoesntStayOnTheOldScripts() throws {
        let overview = try XCTUnwrap(URL(string: "https://app.example.com/app/overview"))
        let navigator = try XCTUnwrap(pool.navigator(for: PagePool.mainHostId))
        recordFromHere()

        pool.onPageInvalidated(PagePool.mainNavigatorName, url: overview.absoluteString)
        drainMainQueue()

        XCTAssertTrue(recorded.contains { $0.hasPrefix("page's scripts changed, loaded again page=\(PagePool.mainNavigatorName)") }, "\(recorded)")
        XCTAssertEqual(screenURL(of: navigator), overview)
    }

    func testBackAfterAWhileAwayABackStraightAwayCountsAsMovingOnSoThePageItShowsIsToldOnlyOnceThatItIsShown() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        inboxInASlot()
        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter
        recordFromHere()

        pool.onWillEnterForeground()
        XCTAssertTrue(pool.back())
        drainMainQueue(for: PagePoolRules.returnCheckDelay + 0.3)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "precondition: back showed main")
        XCTAssertFalse(recorded.contains { $0.hasPrefix("back after a while away") }, "\(recorded)")
    }

    func testBackFromAShortTripThePageOnScreenIsLeftAlone() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        pool.onEnteredBackground()
        clock += 20

        pool.onWillEnterForeground()
        drainMainQueue(for: PagePoolRules.returnCheckDelay + 0.3)

        XCTAssertFalse(spy(PagePool.mainHostId)?.evaluated.contains { $0.contains("__pagePoolShown") } ?? false)
    }

    func testRestoringWhenNothingWasSavedLeavesTheAppToOpenOnItsStartPageNextTime() {
        pool.restore(from: NSUserActivity(activityType: "something-else"))

        XCTAssertNil(pool.activityToSave(), "nothing was brought back, so there's nothing to keep")
    }

    // MARK: - A web view ending

    /// Stands in for Hotwire as a web view's navigation delegate.
    private final class HotwireNavigation: NSObject, WKNavigationDelegate {
        private(set) var processEnded = 0
        private(set) var finished = 0

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { processEnded += 1 }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished += 1 }
    }

    /// Ends the web view's process as iOS does, through the navigation delegate WebKit holds.
    private func endProcess(of webView: PageWebView) throws {
        let relay = try XCTUnwrap(webView.relay, "Hotwire set itself as the navigation delegate")
        relay.webViewWebContentProcessDidTerminate(webView)
    }

    func testAHiddenPageWhoseWebViewEndedIsLetGoRatherThanLoadedAgainOutOfSight() throws {
        switchOn()
        inboxInASlot()
        XCTAssertTrue(pool.back())
        let inboxHost = 1
        let webView = try XCTUnwrap(spy(inboxHost))
        let hotwire = HotwireNavigation()
        webView.navigationDelegate = hotwire

        try endProcess(of: webView)

        XCTAssertEqual(hotwire.processEnded, 0, "Hotwire isn't asked to load it again out of sight")
        assertEventually("the page to go") { !self.pool.state.isLive(inboxHost) }
        XCTAssertNil(pool.navigator(for: inboxHost))
    }

    func testThePageOnScreenWhoseWebViewEndedIsLoadedAgainByHotwire() throws {
        switchOn()
        inboxInASlot()
        let webView = try XCTUnwrap(spy(1))
        let hotwire = HotwireNavigation()
        webView.navigationDelegate = hotwire

        try endProcess(of: webView)
        drainMainQueue()

        XCTAssertEqual(hotwire.processEnded, 1)
        XCTAssertTrue(pool.state.isLive(1))
    }

    func testMainWhoseWebViewEndedOutOfSightIsLoadedAgainByHotwire() throws {
        switchOn()
        let webView = try XCTUnwrap(spy(PagePool.mainHostId))
        // As the scene sets main up, so the pool hears its web view ending.
        pool.prepare(webView, for: pool.main.rootViewController)
        inboxInASlot()
        let hotwire = HotwireNavigation()
        webView.navigationDelegate = hotwire

        try endProcess(of: webView)
        drainMainQueue()

        XCTAssertEqual(hotwire.processEnded, 1, "main is never let go, so Hotwire loads it again")
        XCTAssertTrue(pool.state.isLive(PagePool.mainHostId))
        XCTAssertEqual(pool.state.urlOf(PagePool.mainHostId), overview.absoluteString)
    }

    func testAHiddenPageWhoseWebViewHotwireRebuiltIsLetGo() {
        switchOn()
        inboxInASlot()
        XCTAssertTrue(pool.back())

        // Hotwire builds a new web view when the app comes back to find the old
        // one's process ended, which `prepare` notes as here.
        pool.noteSessionWebView(SpyWebView(frame: .zero, configuration: WKWebViewConfiguration()), of: 1)

        assertEventually("the hidden page to go") { !self.pool.state.isLive(1) }
        XCTAssertNil(pool.navigator(for: 1))
    }

    func testAHiddenPageWhoseWebViewEndedButCameOnScreenMeanwhileIsLoadedAgain() {
        switchOn()
        inboxInASlot()
        recordFromHere()

        pool.letGoAfterItsWebViewEnded(1, loadAgainIfKept: true)

        XCTAssertTrue(pool.state.isLive(1), "the page on screen stays")
        XCTAssertTrue(recorded.contains { $0.hasPrefix("web view ended, loaded again page=page-0") }, "\(recorded)")
        XCTAssertFalse(recorded.contains { $0.hasPrefix("hidden page's web view ended") }, "\(recorded)")
    }

    func testThePageOnScreenWhoseWebViewEndedIsSentBackToThePageItHadMovedOnTo() throws {
        switchOn()
        inboxInASlot()
        // The person moved on within the page, so its screen still says inbox.
        pool.onLoaded("page-0", url: calendar.absoluteString)
        let webView = try XCTUnwrap(spy(1))
        webView.navigationDelegate = HotwireNavigation()
        try endProcess(of: webView)
        let before = webView.evaluated.count

        // Hotwire loads the address the page's screen was opened for.
        pool.onLoaded("page-0", url: inbox.absoluteString)

        let sent = webView.evaluated.dropFirst(before)
        XCTAssertTrue(sent.contains { $0.isVisit(to: "schedules/me") }, "\(Array(sent))")
    }

    func testAPageLoadingIntoAReusedWebViewThatEndedLoadsThePageTappedNotTheOneBefore() throws {
        pool.state.capacity = 2
        switchOn()
        inboxInASlot()
        XCTAssertTrue(pool.back())
        pool.navigate(calendar)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: inbox's web view is reused for calendar")
        let webView = try XCTUnwrap(spy(1))
        webView.navigationDelegate = HotwireNavigation()
        try endProcess(of: webView)
        let before = webView.evaluated.count

        // Hotwire loads the page the web view's screen was opened for, inbox.
        pool.onLoaded("page-0", url: inbox.absoluteString)

        let sent = webView.evaluated.dropFirst(before)
        XCTAssertTrue(sent.contains { $0.isVisit(to: "schedules/me") }, "\(Array(sent))")
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "inbox doesn't come forward as the page tapped")
    }

    func testThePageOnScreenWhoseWebViewEndedIsKept() {
        switchOn()
        inboxInASlot()

        pool.letGoAfterItsWebViewEnded(1)

        XCTAssertTrue(pool.state.isLive(1))
    }

    func testAPageWebViewPassesItsNavigationOnToHotwire() throws {
        let webView = PageWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let hotwire = HotwireNavigation()

        webView.navigationDelegate = hotwire

        XCTAssertTrue(webView.navigationDelegate === hotwire, "Hotwire still finds itself there")
        let relay = try XCTUnwrap(webView.relay)
        XCTAssertTrue(relay.responds(to: #selector(WKNavigationDelegate.webView(_:didFinish:))))
        (relay as WKNavigationDelegate).webView?(webView, didFinish: nil)
        XCTAssertEqual(hotwire.finished, 1)
        (relay as WKNavigationDelegate).webView?(webView, didCommit: nil)
        relay.webViewWebContentProcessDidTerminate(webView)
        XCTAssertEqual(hotwire.processEnded, 1, "a web view the pool doesn't let go is loaded again by Hotwire")
    }

    /// Stands in for Hotwire deciding on each navigation.
    private final class DecidingNavigation: NSObject, WKNavigationDelegate {
        private(set) var decided = 0
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decided += 1
            decisionHandler(.cancel)
        }
    }

    private final class NoNavigationAction: WKNavigationAction {}

    private final class ShowableResponse: WKNavigationResponse {
        override var canShowMIMEType: Bool { true }
    }

    private final class UnshowableResponse: WKNavigationResponse {
        override var canShowMIMEType: Bool { false }
    }

    // A response made outside WebKit crashes the tests when it's freed, so
    // these two are made once and kept for the whole run.
    private static let showable = ShowableResponse()
    private static let unshowable = UnshowableResponse()

    private final class ChallengeSender: NSObject, URLAuthenticationChallengeSender {
        func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
        func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
        func cancel(_ challenge: URLAuthenticationChallenge) {}
    }

    func testAPageWebViewPassesDecisionsToHotwireAndAnswersThemItselfOnceHotwireHasGone() throws {
        let webView = PageWebView(frame: .zero, configuration: WKWebViewConfiguration())
        var deciding: DecidingNavigation? = DecidingNavigation()
        webView.navigationDelegate = deciding
        let relay = try XCTUnwrap(webView.relay)
        var policies: [WKNavigationActionPolicy] = []

        relay.webView(webView, decidePolicyFor: NoNavigationAction()) { policies.append($0) }
        XCTAssertEqual(deciding?.decided, 1)
        XCTAssertEqual(policies, [.cancel], "Hotwire's own decision")

        deciding = nil
        XCTAssertNil(relay.target, "precondition: Hotwire's delegate has gone while the web view lives")
        relay.webView(webView, decidePolicyFor: NoNavigationAction()) { policies.append($0) }
        XCTAssertEqual(policies, [.cancel, .allow], "the page isn't left waiting on a decision")

        var responses: [WKNavigationResponsePolicy] = []
        relay.webView(webView, decidePolicyFor: Self.showable) { responses.append($0) }
        relay.webView(webView, decidePolicyFor: Self.unshowable) { responses.append($0) }
        XCTAssertEqual(responses, [.allow, .cancel], "as WebKit decides with no delegate")

        let challenge = URLAuthenticationChallenge(
            protectionSpace: URLProtectionSpace(host: "app.example.com", port: 443, protocol: "https", realm: nil, authenticationMethod: nil),
            proposedCredential: nil, previousFailureCount: 0, failureResponse: nil, error: nil, sender: ChallengeSender()
        )
        var dispositions: [URLSession.AuthChallengeDisposition] = []
        relay.webView(webView, didReceive: challenge) { disposition, _ in dispositions.append(disposition) }
        XCTAssertEqual(dispositions, [.performDefaultHandling])

        // The rest just do nothing, rather than end the app.
        relay.webView(webView, didStartProvisionalNavigation: nil)
        relay.webView(webView, didCommit: nil)
        relay.webView(webView, didFinish: nil)
        relay.webView(webView, didFail: nil, withError: URLError(.cancelled))
        relay.webView(webView, didFailProvisionalNavigation: nil, withError: URLError(.cancelled))
        relay.webViewWebContentProcessDidTerminate(webView)
    }

    func testARebuiltWebViewIsToldApartFromTheOneBefore() {
        let recovery = WebViewRecovery()
        let first = WKWebView()

        XCTAssertFalse(recovery.note(first, of: 1, at: inbox.absoluteString))
        XCTAssertFalse(recovery.note(first, of: 1, at: inbox.absoluteString))
        XCTAssertTrue(recovery.note(WKWebView(), of: 1, at: inbox.absoluteString))
    }

    func testAWebViewBuiltAfterTheOneBeforeHasGoneIsStillToldApart() throws {
        // The new web view may be given the old one's memory, so it is told apart by the old one having gone.
        let recovery = WebViewRecovery()
        weak var before: WKWebView?
        autoreleasepool {
            let first = WKWebView()
            before = first
            recovery.note(first, of: 1, at: inbox.absoluteString)
        }
        try XCTSkipIf(before != nil, "WebKit hasn't let the first web view go yet, so this can't check that case")

        XCTAssertTrue(recovery.note(WKWebView(), of: 1, at: inbox.absoluteString))
    }
}

final class PagePoolOutOfSightResilienceTests: PagePoolTestCase {
    override var keepsSpare: Bool { true }

    override func setUp() {
        super.setUp()
        pool.state.capacity = 4
    }

    private func spareName() throws -> String {
        pool.navigatorName(try XCTUnwrap(pool.state.warmHostId, "a spare has started"))
    }

    func testASpareThatFailsToLoadGoesAndNoneIsTriedHoweverLongItHasBeenUntilThePersonMovesOn() throws {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }

        for failure in 1...3 {
            pool.onLoadFailed(try spareName(), url: spare.absoluteString)
            drainMainQueue()
            XCTAssertNil(pool.state.warmHostId, "failure \(failure): the spare goes")
            XCTAssertNil(pool.outOfSight.lookAgainAt, "failure \(failure): nothing is timed to try again")
            clock += 60 * 60
            pool.outOfSight.whenQuiet()
            drainMainQueue()
            XCTAssertNil(pool.state.warmHostId, "failure \(failure): none is tried, however long it has been")

            pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
            drainMainQueue()
            XCTAssertNil(pool.state.warmHostId, "failure \(failure): the page on screen loading again, as a live update does, isn't moving on")

            pool.navigate([inbox, calendar, inbox][failure - 1])
            pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
            assertEventually("failure \(failure): a spare is tried again once the person has moved on") {
                self.pool.state.warmHostId != nil
            }
        }
    }

    /// Runs `body` with fallbacks reported into the list it is given, still failing the test on a fault.
    private func reportingFallbacks(_ body: (_ reported: () -> [String]) throws -> Void) rethrows {
        var reported: [String] = []
        let previous = PagePoolEvents.problems
        PagePoolEvents.problems = { kind, line in
            if kind == .fault { XCTFail("the pool reported a fault: \(line)") }
            if kind == .fallback { reported.append(line) }
        }
        defer { PagePoolEvents.problems = previous }
        try body { reported }
    }

    func testAPageOnScreenThatNeverSaysItFinishedLoadingIsReportedOnce() {
        pool.options = PagePoolOptions(waitsForSettledPage: true, keepsSpare: false)
        pool.outOfSight.settleWaitLimit = 0
        switchOn()

        reportingFallbacks { reported in
            pool.outOfSight.whenQuiet()
            drainMainQueue()
            pool.outOfSight.whenQuiet()
            drainMainQueue()
            XCTAssertEqual(reported().filter { $0.hasPrefix("page on screen never said it finished loading") }.count, 1, "\(reported())")

            pool.onPageSettled(PagePool.mainNavigatorName, settled: false)
            pool.outOfSight.whenQuiet()
            drainMainQueue()
            XCTAssertEqual(reported().filter { $0.hasPrefix("page on screen never said it finished loading") }.count, 2, "once more for its next load")
        }
    }

    func testThePageOnScreenGetsItsFullWaitToFinishLoadingAgainOnceTheAppIsBack() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        pool.options = PagePoolOptions(waitsForSettledPage: true, keepsSpare: false)
        switchOn()
        pool.outOfSight.whenQuiet()
        drainMainQueue()
        XCTAssertEqual(pool.outOfSight.lookAgainAt, clock + PagePoolRules.settleWaitLimit, "precondition: waiting for main to finish loading")

        pool.onEnteredBackground()
        clock += PagePoolRules.settleWaitLimit * 2
        pool.onWillEnterForeground()
        drainMainQueue()

        XCTAssertEqual(pool.outOfSight.lookAgainAt, clock + PagePoolRules.settleWaitLimit, "the time away doesn't count")
    }

    func testAPageLoadingAheadIsntGivenUpOnWhileTheAppIsAwayAndGetsItsFullTimeOnceBack() throws {
        Hotwire.config.makeCustomWebView = { configuration in
            let webView = SpyWebView(frame: .zero, configuration: configuration)
            webView.reply = true
            return webView
        }
        pool.outOfSight.giveUpAfter = 1
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        pool.onLoaded(try spareName(), url: spare.absoluteString)
        drainMainQueue()
        let ahead = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString), "calendar is loading ahead")
        XCTAssertTrue(containers.starting === pool.navigator(for: ahead)?.rootViewController, "precondition: still starting")

        pool.onEnteredBackground()
        drainMainQueue(for: 1.3)
        XCTAssertTrue(containers.starting === pool.navigator(for: ahead)?.rootViewController, "not given up on while the app is away")

        pool.onWillEnterForeground()
        drainMainQueue(for: 0.5)
        XCTAssertTrue(containers.starting === pool.navigator(for: ahead)?.rootViewController, "its full time again once back")
        // A new spare may start in the slot calendar leaves, so calendar is looked for by its address.
        assertEventually("it to be given up on once its time is up") { self.pool.state.hiddenHostAt(self.calendar.absoluteString) == nil }
    }

    func testAfterAMemoryWarningNothingLoadsOutOfSightUntilTheRestIsOverThenTheSpareStartsByItself() {
        pool.outOfSight.memoryRest = 0.3
        var clock: TimeInterval = 1000
        pool.now = { clock }
        switchOn()
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }

        pool.onMemoryWarning()
        drainMainQueue(for: 0.5)

        XCTAssertNil(pool.state.warmHostId, "no spare starts while the pool's clock says the rest isn't over")
        XCTAssertNotNil(pool.outOfSight.lookAgainAt, "it looks again once the rest is over")
        clock += 1
        assertEventually("the spare to start again") { self.pool.state.warmHostId != nil }
    }

    func testTheRestAfterAMemoryWarningIsFiveMinutes() {
        XCTAssertEqual(pool.outOfSight.memoryRest, 5 * 60)
    }

    func testComingBackStartsTheSpareAgainStraightAway() {
        switchOn()
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        pool.onEnteredBackground()
        XCTAssertNil(pool.state.warmHostId, "the spare goes while the app is away")

        pool.onWillEnterForeground()

        assertEventually("the spare to start again") { self.pool.state.warmHostId != nil }
    }

    func testBackAfterAWhileAwayNothingStartsOutOfSightBeforeThePageOnScreenChecksItself() throws {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter
        recordFromHere()

        pool.onWillEnterForeground()

        assertEventually("the spare to start again") { self.pool.state.warmHostId != nil }
        let checked = try XCTUnwrap(recorded.firstIndex { $0.hasPrefix("back after a while away") }, "\(recorded)")
        let started = try XCTUnwrap(recorded.firstIndex { $0.hasPrefix("spare started") })
        XCTAssertLessThan(checked, started)
    }

    func testBackAfterAWhileAwayForANotificationOrLinkWorkOutOfSightDoesntWaitForTheCheckItSkips() {
        for openedBeforeComingBack in [true, false] {
            var clock: TimeInterval = 100
            pool.now = { clock }
            switchOn()
            assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
            pool.onEnteredBackground()
            clock += PagePoolRules.returnCheckAfter

            if openedBeforeComingBack { pool.onOpenedFromOutside() }
            pool.onWillEnterForeground()
            if !openedBeforeComingBack { pool.onOpenedFromOutside() }
            drainMainQueue(for: PagePoolRules.returnCheckDelay / 2)

            XCTAssertNotNil(pool.state.warmHostId, "opened before coming back: \(openedBeforeComingBack)")
        }
    }

    func testBackAfterAWhileAwayNothingStartsOutOfSightUntilThePageOnScreenSaysItHasFinishedAgain() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        pool.options = PagePoolOptions(waitsForSettledPage: true, keepsSpare: true)
        switchOn()
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter

        pool.onWillEnterForeground()
        assertEventually("the page on screen to check") { self.recorded.contains { $0.hasPrefix("back after a while away") } }
        drainMainQueue(for: 0.3)
        XCTAssertNil(pool.state.warmHostId, "the page on screen may be refreshing")

        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        assertEventually("the spare to start once it has finished") { self.pool.state.warmHostId != nil }
    }

    func testBackAfterAWhileAwayATabLoadingAheadThatLandsInThatMomentStartsNothingOutOfSightBeforeTheCheck() throws {
        Hotwire.config.makeCustomWebView = { configuration in
            let webView = SpyWebView(frame: .zero, configuration: configuration)
            webView.reply = true
            return webView
        }
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        pool.onLoaded(try spareName(), url: spare.absoluteString)
        drainMainQueue()
        let ahead = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString), "precondition: calendar is loading ahead in what was the spare")
        XCTAssertNil(pool.state.warmHostId, "precondition")
        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter
        recordFromHere()

        pool.onWillEnterForeground()
        pool.onLoaded(pool.navigatorName(ahead), url: calendar.absoluteString)
        drainMainQueue()
        XCTAssertNil(pool.state.warmHostId, "not before the check")

        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        let checked = try XCTUnwrap(recorded.firstIndex { $0.hasPrefix("back after a while away") }, "\(recorded)")
        let started = try XCTUnwrap(recorded.firstIndex { $0.hasPrefix("spare started") })
        XCTAssertLessThan(checked, started)
    }

    func testAnAppStartedInTheBackgroundStartsNothingOutOfSightUntilItComesForward() {
        let center = NotificationCenter()
        pool.observeSystem(center: center, inBackground: true)
        switchOn()
        drainMainQueue()
        XCTAssertNil(pool.state.warmHostId, "iOS never said the app went into the background, but it is there")

        center.post(name: UIScene.willEnterForegroundNotification, object: nil)

        assertEventually("the spare to start once the app is in front") { self.pool.state.warmHostId != nil }
    }
}
