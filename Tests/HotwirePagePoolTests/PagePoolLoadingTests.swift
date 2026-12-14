import HotwireNative
import WebKit
import XCTest

@testable import HotwirePagePool

final class PagePoolLoadingTests: PagePoolTestCase {
    /// Holds a page back until the test says its web view has drawn.
    private final class HeldFrames: FrameWaiter {
        private(set) var waiting: [() -> Void] = []
        func whenReady(_ webView: WKWebView, _ ready: @escaping () -> Void) { waiting.append(ready) }
        func draw() { waiting.forEach { $0() } }
    }

    override func setUp() {
        super.setUp()
        switchOn()
    }

    // MARK: - The spinner

    func testThePageOnScreenShowsTheSpinnerWhileAPageLoadsBehindIt() {
        pool.navigate(inbox)

        XCTAssertTrue(host.isShowingLoading)
    }

    func testTheSpinnerGoesOnceThePageComesForward() {
        inboxInASlot()

        XCTAssertFalse(host.isShowingLoading)
    }

    func testTheSpinnerGoesWhenTheLoadIsAbandoned() {
        pool.navigate(inbox)

        pool.cancelLoad()

        XCTAssertFalse(host.isShowingLoading)
    }

    // MARK: - The page being left

    private func leavingCalls(_ hostId: Int) -> [String] {
        spy(hostId)?.evaluated.filter { $0.contains("__pagePoolLeaving") } ?? []
    }

    func testALoadBehindTellsThePageOnScreenItIsBeingLeftAndTellsItItStaysWhenTheLoadIsCalledOff() {
        pool.navigate(inbox)
        XCTAssertEqual(leavingCalls(PagePool.mainHostId), [PageScripts.leaving(true)])

        pool.cancelLoad()

        XCTAssertEqual(leavingCalls(PagePool.mainHostId), [PageScripts.leaving(true), PageScripts.leaving(false)])
    }

    func testThePageALoadBehindReplacesOnScreenIsntToldItStays() {
        inboxInASlot()

        XCTAssertEqual(pool.state.currentHostId, 1, "precondition: inbox came forward")
        XCTAssertEqual(leavingCalls(PagePool.mainHostId), [PageScripts.leaving(true)])
    }

    func testComingBackWithAPageStillLoadingBehindTellsThePageOnScreenAgainThatItIsBeingLeft() {
        pool.navigate(inbox)
        pool.onEnteredBackground()

        pool.onWillEnterForeground()

        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: inbox still loads")
        XCTAssertEqual(leavingCalls(PagePool.mainHostId), [PageScripts.leaving(true), PageScripts.leaving(true)])
    }

    // MARK: - Coming forward

    func testAPageThatHasLoadedComesForwardOnlyOnceItsWebViewHasDrawnIt() {
        let frames = HeldFrames()
        pool.frames = frames
        pool.navigate(inbox)

        pool.onLoaded("page-0", url: inbox.absoluteString)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "not drawn yet, so the page on screen stays")

        frames.draw()
        XCTAssertEqual(pool.state.currentHostId, 1)
    }

    func testMainWhoseScriptsChangedIsLoadedAgainAtItsPage() throws {
        let navigator = try XCTUnwrap(pool.navigator(for: PagePool.mainHostId))
        recordFromHere()

        pool.onPageInvalidated(PagePool.mainNavigatorName, url: overview.absoluteString)
        drainMainQueue()

        XCTAssertTrue(recorded.contains { $0.hasPrefix("page's scripts changed, loaded again page=\(PagePool.mainNavigatorName)") }, "\(recorded)")
        XCTAssertEqual(screenURL(of: navigator), overview)
    }

    func testAPageThatLoadedBehindIsToldItsShownAsItComesForwardSoItListsThePagesToLoadAhead() {
        pool.navigate(inbox)
        XCTAssertFalse(spy(1)?.evaluated.contains { $0.contains("__pagePoolShown") } ?? true, "not while it loads behind")

        pool.onLoaded("page-0", url: inbox.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertTrue(spy(1)?.evaluated.contains(PageScripts.shown(firstShow: false)) ?? false)
    }

    func testADrawReportForALoadTheUserHasSinceAbandonedBringsNothingForward() {
        let frames = HeldFrames()
        pool.frames = frames
        pool.navigate(inbox)
        pool.onLoaded("page-0", url: inbox.absoluteString)

        pool.cancelLoad()
        frames.draw()

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
    }

    func testAPageWaitsWhileHotwireStillCoversItsWebViewButOnlyForTheFrameFallback() {
        let webView = WKWebView()
        webView.isHidden = true
        var ready = false

        DrawnFrames().whenReady(webView) { ready = true }
        drainMainQueue(for: PagePoolRules.frameFallback / 2)
        XCTAssertFalse(ready, "Hotwire's blank cover would come forward")

        assertEventually("the page to come forward anyway, with taps held no longer", timeout: PagePoolRules.frameFallback + 2) { ready }
    }

    func testAPageLoadingIntoAReusedNavigatorComesForwardOnlyOnceItsVisitHasSettled() throws {
        pool = makePool(totalMemory: 2 * gigabyte)
        inboxInASlot()
        pool.navigate(calendar)
        let webView = try XCTUnwrap(spy(PagePool.mainHostId))
        webView.settled = false

        pool.onLoaded(PagePool.mainNavigatorName, url: calendar.absoluteString)
        XCTAssertEqual(pool.state.currentHostId, 1, "a visit still under way may be the old page's")

        webView.settled = true
        pool.onLoaded(PagePool.mainNavigatorName, url: calendar.absoluteString)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
    }

    func testAPageNotToBeKeptStaysAsTheCoverUntilTheKeptPageComingBackHasDrawn() throws {
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)
        pool.onPageLoaded("page-1", owner: "owner-a", keep: false, enabled: true)
        let calendarPage = try XCTUnwrap(pool.navigator(for: 2)?.rootViewController)
        let frames = HeldFrames()
        pool.frames = frames

        XCTAssertTrue(pool.back())

        XCTAssertTrue(containers.cover === calendarPage, "inbox has to draw again before it is seen")
        XCTAssertNotNil(pool.navigator(for: 2), "calendar still covers it, so it isn't let go yet")

        frames.draw()

        XCTAssertNil(containers.cover)
        XCTAssertNil(pool.navigator(for: 2), "calendar wasn't to be kept, so it goes once inbox has drawn")
    }

    func testAKeptPageComingBackStaysBehindThePageOnScreenUntilItHasDrawn() throws {
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)
        let inboxPage = try XCTUnwrap(pool.navigator(for: 1)?.rootViewController)
        let calendarPage = try XCTUnwrap(pool.navigator(for: 2)?.rootViewController)
        XCTAssertFalse(containers.isInWindow(inboxPage), "precondition: inbox left the window")
        let frames = HeldFrames()
        pool.frames = frames

        XCTAssertTrue(pool.back())

        XCTAssertTrue(containers.current === inboxPage)
        XCTAssertTrue(containers.cover === calendarPage, "inbox has to draw again before it is seen")
        frames.draw()
        XCTAssertNil(containers.cover)
        XCTAssertFalse(containers.isInWindow(calendarPage))
    }

    func testASessionChangeWhileMainCoversAKeptPageUncoversItBeforeMainLoadsTheLoginPage() throws {
        inboxInASlot()
        XCTAssertTrue(pool.back())
        let inboxPage = try XCTUnwrap(pool.navigator(for: 1)?.rootViewController)
        assertEventually("inbox to leave the window") { !self.containers.isInWindow(inboxPage) }
        let frames = HeldFrames()
        pool.frames = frames
        pool.navigate(inbox)
        XCTAssertTrue(containers.cover === pool.main.rootViewController, "precondition: main covers inbox while it draws")

        pool.onSessionChanged(from: "page-0")

        XCTAssertNil(containers.cover, "main's blank loading screen isn't shown over inbox")
        XCTAssertTrue(inboxPage.view.isUserInteractionEnabled)
    }

    func testAPageLoadedNativelyOnScreenKeepsAPictureOfItUntilItHasLoaded() {
        // On screen, as the page always is when it's loaded again, so it has drawn a picture to hold.
        let scene = UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = parent
        window.isHidden = false
        parent.view.subviews.first?.frame = window.bounds
        inboxInASlot()
        parent.view.layoutIfNeeded()
        drainMainQueue(for: 0.3)
        pool.onErrorShown("page-0")

        pool.visitInPlace(1, inbox.absoluteString)
        XCTAssertTrue(containers.isHoldingPicture, "Hotwire's new screen would show empty")

        pool.onLoaded("page-0", url: inbox.absoluteString)
        XCTAssertFalse(containers.isHoldingPicture)
        window.isHidden = true
    }

    func testAPageThatFailsToLoadBehindComesForwardWithoutTheBar() {
        pool.navigate(inbox)

        pool.onLoadFailed("page-0", url: inbox.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertEqual(host.failed, ["page-0"], "the host hears which page failed")
    }

    func testASecondTapOnAPageStillLoadingLeavesItToFinish() {
        pool.navigate(inbox)

        pool.navigate(inbox)

        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
    }

    func testALateRenderOfAnAbandonedPageInAReusedNavigatorDoesNotBringItForward() throws {
        pool = makePool(totalMemory: 2 * gigabyte)
        pool.navigate(inbox)
        // The page answers the visit to calendar a moment later, so inbox's render arrives first.
        try XCTUnwrap(spy(1)).holdsAnswers = true
        pool.navigate(calendar)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: inbox's navigator is reused for calendar")

        pool.onLoaded("page-0", url: inbox.absoluteString)
        spy(1)?.answerHeldScripts()
        drainMainQueue()

        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertEqual(pool.state.stackEntries.last?.url, calendar.absoluteString, "the new load keeps its place")
    }

    func testAFailureOfThePageAReusedNavigatorHeldBeforeLeavesTheNewLoadBehind() {
        pool = makePool(totalMemory: 2 * gigabyte)
        pool.navigate(inbox)
        pool.navigate(calendar)

        pool.onLoadFailed("page-0", url: inbox.absoluteString)
        drainMainQueue()

        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)

        pool.onLoadFailed("page-0", url: calendar.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, 1, "the new load's own failure comes forward")
    }

    func testAPageLoadingIntoAReusedNavigatorDoesNotBringBackTheTabsOfThePageItReplaced() {
        pool = makePool(totalMemory: 2 * gigabyte)
        switchOn()
        inboxInASlot()

        pool.navigate(calendar)

        XCTAssertEqual(pool.state.loadingHostId, PagePool.mainHostId, "precondition: main's web view is reused")
        XCTAssertTrue(host.dropped.contains(PagePool.mainNavigatorName))
    }

    func testALoadIntoAReusedNavigatorThatNeverDrawsIsAskedForNativelyInTheEnd() {
        pool = makePool(totalMemory: 2 * gigabyte)
        switchOn()
        pool.loadTimeout = 0.05
        pool.loadBehind.stalledGiveUp = 0.05
        inboxInASlot()

        pool.navigate(calendar)

        assertEventually("the stalled load to be asked for natively and come forward") {
            self.pool.state.currentHostId == PagePool.mainHostId
        }
    }

    func testALoadWaitingBehindWhileTheAppIsAwayGetsItsWholeTimeoutOnceItIsBack() {
        pool.loadTimeout = 0.05
        pool.navigate(inbox)

        pool.onEnteredBackground()
        drainMainQueue(for: 0.2)
        XCTAssertEqual(pool.state.loadingHostId, 1, "its clock stopped while the app was away")

        pool.onWillEnterForeground()
        assertEventually("the page to come forward once its timeout runs out again") { self.pool.state.currentHostId == 1 }
    }

    // MARK: - Going to the page on screen

    func testGoingToThePageOnScreenWhileAnotherLoadsBehindTellsThePagesTheLoadHasGone() {
        pool.navigate(inbox)
        let before = spy(PagePool.mainHostId)?.evaluated.count ?? 0

        pool.navigate(overview)

        XCTAssertNil(pool.state.loadingHostId)
        let sent = spy(PagePool.mainHostId)?.evaluated.dropFirst(before) ?? []
        XCTAssertTrue(sent.contains { $0.contains(#""pendingLoad":false"#) })
    }

    // MARK: - Back

    func testBackFromThePageWithAPageLoadingBehindAbandonsTheLoadAndStays() {
        pool.navigate(inbox)

        pool.backFrom(PagePool.mainNavigatorName)

        XCTAssertNil(pool.state.loadingHostId)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
    }

    func testBackFromThePageWithAPageBehindGoesBackToIt() {
        inboxInASlot()

        pool.backFrom("page-0")

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
    }

    func testBackFromThePageWithNothingBehindStaysPut() {
        let evaluatedBefore = spy(PagePool.mainHostId)?.evaluated.count

        pool.backFrom(PagePool.mainNavigatorName)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertEqual(spy(PagePool.mainHostId)?.evaluated.count, evaluatedBefore, "nothing is run in the page, whose own history may be another page's")
    }

    // MARK: - Refreshing in place

    func testAPageLoadedAgainFromScratchAfterADeployMidRefreshShowsItsFailureAsNothingIsLeftToKeep() {
        pool.onRefreshingInPlace(PagePool.mainNavigatorName)

        pool.onPageInvalidated(PagePool.mainNavigatorName, url: "https://app.example.com/app/overview")

        XCTAssertFalse(pool.takeFailedRefresh(PagePool.mainNavigatorName))
    }

    func testThePageOnScreenWhoseScriptsChangedIsLoadedAgainOnItsNewScreen() throws {
        inboxInASlot()
        let navigator = try XCTUnwrap(pool.navigator(for: 1))
        recordFromHere()

        pool.onPageInvalidated("page-0", url: inbox.absoluteString)
        drainMainQueue()

        XCTAssertTrue(recorded.contains { $0.hasPrefix("page's scripts changed, loaded again page=page-0") }, "\(recorded)")
        XCTAssertEqual(screenURL(of: navigator), inbox)
        XCTAssertFalse(recorded.contains { $0.hasPrefix("new screen to reload not found") }, "the reload found the new screen \(recorded)")
        XCTAssertEqual(pool.state.currentHostId, 1, "and it stays on screen")
    }

    func testThePageOnScreenIsntLoadedAgainWhileThePageTappedLoadsBehindIt() {
        pool.navigate(inbox)
        XCTAssertNotNil(pool.state.loadingHostId, "precondition: inbox loads behind")
        recordFromHere()

        pool.reloadPage(PagePool.mainNavigatorName)

        XCTAssertFalse(recorded.contains { $0.hasPrefix("reload ") }, "\(recorded)")
        XCTAssertNotNil(pool.state.loadingHostId)
    }

    func testThePageOnScreenIsToldWhenATapOvertakesTheReloadItWasPromised() {
        pool.navigate(inbox)

        pool.reloadPage(PagePool.mainNavigatorName)

        XCTAssertEqual(spy(PagePool.mainHostId)?.evaluated.filter { $0.contains("__pagePoolReloadTurnedDown") }, [PageScripts.reloadTurnedDown])
    }

    func testAPageThatAsksToBeLoadedAgainFromScratchMidRefreshShowsItsFailureAsNothingIsLeftToKeep() {
        switchOn()
        pool.onRefreshingInPlace(PagePool.mainNavigatorName)

        pool.reloadPage(PagePool.mainNavigatorName)

        XCTAssertFalse(pool.takeFailedRefresh(PagePool.mainNavigatorName))
    }

    func testARefreshAnotherVisitOvertookNoLongerKeepsThePageOnAFailure() {
        pool.onRefreshingInPlace(PagePool.mainNavigatorName)

        pool.onRefreshEnded(PagePool.mainNavigatorName)

        XCTAssertFalse(pool.takeFailedRefresh(PagePool.mainNavigatorName))
    }

    func testThePageOnScreenAskingToBeLoadedAgainIsLoadedFromScratch() throws {
        // On screen, as Hotwire only loads again a page whose screen has appeared.
        let scene = UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = parent
        window.isHidden = false
        parent.view.subviews.first?.frame = window.bounds
        inboxInASlot()
        parent.view.layoutIfNeeded()
        drainMainQueue(for: 0.3)
        let webView = try XCTUnwrap(spy(1))
        // The page has moved on inside itself since its screen was opened at inbox,
        // and has drawn there, so Hotwire takes its address from the web view.
        webView.shownURL = calendar
        try XCTUnwrap(pool.navigator(for: 1)?.rootViewController.topViewController as? VisitableViewController).visitableDidRender()
        pool.onLoaded("page-0", url: calendar.absoluteString)
        let loadedBefore = webView.loaded.count

        pool.reloadPage("page-0")

        XCTAssertEqual(Array(webView.loaded.dropFirst(loadedBefore)), [calendar], "Hotwire boots the page again, where it is now")
        window.isHidden = true
    }

    func testOnlyThePageOnScreenCanAskToBeLoadedAgain() {
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)
        pool.onTyping("page-0", typing: true)

        pool.reloadPage("page-0")
        // Calendar's page goes to inbox, where the hidden copy is, which stays only while it holds typing.
        pool.onLoaded("page-1", url: inbox.absoluteString)

        XCTAssertTrue(pool.state.isLive(1), "a page out of sight isn't loaded again, so its typing still keeps it")
    }

    // MARK: - A cancelled load into a new web view

    func testALoadIntoANewWebViewThatIsCancelledLetsThatWebViewGo() {
        pool.navigate(inbox)
        XCTAssertEqual(pool.state.loadingHostId, 1)

        pool.cancelLoad()

        XCTAssertFalse(pool.state.isLive(1), "nobody saw it, so it isn't kept")
        XCTAssertNil(pool.navigator(for: 1))
    }

    func testALoadIntoAPageTheUserHadSeenThatIsCancelledKeepsThatPage() {
        pool.state.capacity = 2
        inboxInASlot()
        XCTAssertTrue(pool.back())
        pool.navigate(calendar)
        XCTAssertEqual(pool.state.loadingHostId, 1, "inbox's web view is reused")

        pool.cancelLoad()

        XCTAssertNotNil(pool.navigator(for: 1), "the web view stays, to be used again")
    }

    // MARK: - What the pages are told

    private func lastAnswers(_ hostId: Int) -> String? {
        spy(hostId)?.evaluated.last { $0.contains("__setState") }
    }

    func testThePageThatJustLeftTheScreenForALoadIsToldATapOnItStillCountsForAMoment() {
        let clock: TimeInterval = 100
        pool.now = { clock }

        inboxInASlot()

        let main = lastAnswers(PagePool.mainHostId) ?? ""
        XCTAssertTrue(main.contains(#""current":false"#), main)
        XCTAssertTrue(main.contains(#""justLeftFor":1000"#), main)
        XCTAssertTrue(lastAnswers(1)?.contains(#""justLeftFor":0"#) ?? false, "the page on screen hasn't left")
    }

    func testThePageOnScreenIsToldWhetherThereIsAPageBehindIt() {
        inboxInASlot()
        XCTAssertTrue(lastAnswers(1)?.contains(#""canGoBack":true"#) ?? false)

        XCTAssertTrue(pool.back())

        let main = lastAnswers(PagePool.mainHostId) ?? ""
        XCTAssertTrue(main.contains(#""canGoBack":false"#), "back at main, there is nothing behind it: \(main)")
    }

    func testAPageLoadingBehindCountsAsSomewhereForBackToGo() {
        pool.navigate(inbox)

        let main = lastAnswers(PagePool.mainHostId) ?? ""
        XCTAssertTrue(main.contains(#""pendingLoad":true"#), main)
        XCTAssertTrue(main.contains(#""canGoBack":true"#), main)
    }

    func testANewDocumentIsToldThePoolsAnswersAsSoonAsItStarts() {
        inboxInASlot()
        let before = spy(1)?.evaluated.count ?? 0

        deliver(["action": "started"], from: "page-0")

        XCTAssertEqual(spy(1)?.evaluated.count, before + 1)
        XCTAssertTrue(lastAnswers(1)?.contains(#""current":true"#) ?? false)
    }

    // MARK: - Letting go of a page once it's uncovered

    func testAPageNotToBeKeptGoesOnceUncoveredEvenIfItReportedTheSamePageWithADifferentAddress() {
        pool.state.capacity = 4
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)
        XCTAssertEqual(pool.state.currentHostId, 2)
        // Calendar is marked skip, so it goes once the user leaves it.
        pool.onPageLoaded("page-1", owner: "owner-a", keep: false, enabled: true)
        let frames = HeldFrames()
        pool.frames = frames

        XCTAssertTrue(pool.back())
        XCTAssertTrue(pool.state.isLive(2), "it covers inbox until inbox has drawn")
        pool.onLoaded("page-1", url: calendar.absoluteString + "/")
        frames.draw()

        XCTAssertFalse(pool.state.isLive(2), "the same page, whatever its address looks like")
    }
}
