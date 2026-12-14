import XCTest

@testable import HotwirePagePool

class PagePoolStateTestCase: SiteTestCase {
    let main = 100
    let pageHostIds = [1, 2, 3]

    let overview = "https://app.example.com/app/overview"
    let leave = "https://app.example.com/app/leave"
    let roster = "https://app.example.com/app/schedules/me"
    let settings = "https://app.example.com/app/settings"

    var clock: TimeInterval = 0

    func tick() -> TimeInterval {
        clock += 1
        return clock
    }

    func pool(capacity: Int = 4) -> PagePoolState {
        let pool = PagePoolState(mainHostId: main, pageHostIds: pageHostIds)
        pool.capacity = capacity
        pool.onPageChanged(main, url: "\(overview)?locale=en&time_format=12")
        pool.onShown(main, at: tick())
        return pool
    }

    @discardableResult
    func visit(_ pool: PagePoolState, _ url: String, canGrow: Bool = true) -> PoolAction? {
        let action = pool.navigate(to: url, canGrow: canGrow)
        if let action { landed(pool, action, url) }
        return action
    }

    @discardableResult
    func goBack(_ pool: PagePoolState) -> PoolAction? {
        let action = pool.back(canGrow: true)
        if let action, let url = pool.stackEntries.last?.url { landed(pool, action, url) }
        return action
    }

    /// Lands `action` at `url` in the order the pool sees it: a page loading
    /// behind reports where it landed and then comes forward, while a page
    /// already alive comes forward and then reports.
    func landed(_ pool: PagePoolState, _ action: PoolAction, _ url: String) {
        switch action {
        case .cancel:
            return
        case .load:
            pool.onPageChanged(action.hostId, url: url)
            pool.onShown(action.hostId, at: tick())
        case .show:
            pool.onShown(action.hostId, at: tick())
            pool.onPageChanged(action.hostId, url: url)
        }
    }

    func openSettlingOn(_ pool: PagePoolState, _ url: String, landing: String) -> Int {
        let hostId = pool.navigate(to: url, canGrow: true)!.hostId
        pool.onPageChanged(hostId, url: landing)
        pool.onShown(hostId, at: tick())
        return hostId
    }

    @discardableResult
    func abandonAndLoad(_ pool: PagePoolState, _ url: String) -> PoolAction? {
        pool.cancelPending()
        return pool.navigate(to: url, canGrow: true)
    }

    func withoutQuery(_ url: String) -> String {
        url.components(separatedBy: "?").first ?? url
    }
}

final class PagePoolStateTests: PagePoolStateTestCase {
    // MARK: - Going forward

    func testANewPageLoadsIntoANewWebViewWhileThereIsRoom() {
        XCTAssertEqual(visit(pool(), leave), .load(hostId: 1, url: leave, create: true))
    }

    func testAPageThatIsStillLiveIsShownWithNothingToLoad() {
        let pool = pool()
        visit(pool, leave)

        XCTAssertEqual(visit(pool, overview), .show(hostId: main))
    }

    func testTheLaunchParametersDoNotMakeAPageDifferent() {
        let pool = pool()
        visit(pool, leave)

        XCTAssertEqual(visit(pool, "\(overview)?time_format=24"), .show(hostId: main))
    }

    func testAPageThatMovedStraightOnFromTheAddressItWasOpenedAtIsShownWhenThatAddressIsAskedForAgain() {
        let pool = pool()
        let rosterHost = openSettlingOn(pool, roster, landing: "\(roster)/2026-10-14")
        visit(pool, leave)

        XCTAssertEqual(visit(pool, roster), .show(hostId: rosterHost))
    }

    func testAskingForTheAddressAPageWasOpenedAtWhileOnItLoadsNothing() {
        let pool = pool()
        _ = openSettlingOn(pool, roster, landing: "\(roster)/2026-10-14")

        XCTAssertNil(pool.navigate(to: roster, canGrow: true))
    }

    func testARefreshThatLandsThePageWhereItFirstLandedKeepsTheAddressItWasOpenedAt() {
        let pool = pool()
        let rosterHost = openSettlingOn(pool, roster, landing: "\(roster)/2026-10-14")
        pool.onPageChanged(rosterHost, url: roster)
        pool.onPageChanged(rosterHost, url: "\(roster)/2026-10-14")
        visit(pool, leave)

        XCTAssertEqual(visit(pool, roster), .show(hostId: rosterHost))
    }

    func testAPageTheUserHasMovedOnElsewhereNoLongerAnswersToTheAddressItWasOpenedAt() {
        let pool = pool()
        let rosterHost = openSettlingOn(pool, roster, landing: "\(roster)/2026-10-14")
        pool.onPageChanged(rosterHost, url: "\(roster)/2026-10-21")
        visit(pool, leave)

        let action = visit(pool, roster)

        guard case let .load(hostId, _, _, _) = action else { return XCTFail("expected a load, got \(String(describing: action))") }
        XCTAssertNotEqual(hostId, rosterHost)
    }

    func testANavigatorReusedForAnotherPageForgetsTheAddressItWasOpenedAtBefore() {
        let pool = pool(capacity: 2)
        let rosterHost = openSettlingOn(pool, roster, landing: "\(roster)/2026-10-14")
        visit(pool, overview)

        XCTAssertEqual(visit(pool, leave), .load(hostId: rosterHost, url: leave, create: false))
        XCTAssertFalse(pool.holds(rosterHost, roster))
    }

    func testOtherQueryParametersDoMakeAPageDifferent() {
        let pool = pool()
        visit(pool, leave)

        guard case .load = visit(pool, "\(overview)?date=2026-10-13") else { return XCTFail("expected a load") }
    }

    func testGoingToThePageAlreadyOnScreenDoesNothing() {
        XCTAssertNil(visit(pool(), overview))
    }

    func testOnceFullThePageSeenLongestAgoIsReused() {
        let pool = pool(capacity: 3)
        visit(pool, leave)
        visit(pool, roster)

        XCTAssertEqual(visit(pool, settings), .load(hostId: main, url: settings, create: false))
    }

    func testOnceFullThePageSeenLongestAgoIsReusedEvenWhenItWasNotTheFirstOpened() {
        let pool = pool(capacity: 3)
        visit(pool, leave)
        goBack(pool)
        visit(pool, roster)

        // Main was opened first, but leave was seen longer ago, before going back to main.
        XCTAssertEqual(visit(pool, settings), .load(hostId: 1, url: settings, create: false))
    }

    func testShortOnMemoryAPageIsReusedRatherThanANewWebViewMade() {
        let pool = pool()
        visit(pool, leave)

        XCTAssertEqual(visit(pool, roster, canGrow: false), .load(hostId: main, url: roster, create: false))
    }

    func testAPageShownBeforeItMovedOnAsOnASlowLoadsTimeoutStillAnswersToTheAddressItWasOpenedAt() {
        let pool = pool()
        let hostId = pool.navigate(to: roster, canGrow: true)!.hostId
        pool.onShown(hostId, at: tick())
        pool.onPageChanged(hostId, url: "\(roster)/2026-10-14")
        visit(pool, leave)

        XCTAssertEqual(visit(pool, roster), .show(hostId: hostId))
    }

    func testTheNextDayTheAddressAPageWasOpenedAtLoadsAgainAsItMayNowRedirectSomewhereElse() {
        let pool = pool()
        var day = DateComponents(year: 2026, month: 10, day: 14)
        pool.today = { day }
        let hostId = openSettlingOn(pool, roster, landing: "\(roster)/2026-10-14")
        visit(pool, leave)

        day = DateComponents(year: 2026, month: 10, day: 15)

        XCTAssertNotEqual(pool.navigate(to: roster, canGrow: true), .show(hostId: hostId))
    }

    func testOnceFullAPageNotToBeKeptGivesUpItsWebViewRatherThanOneThatIs() {
        let pool = pool(capacity: 2)
        visit(pool, leave)

        XCTAssertEqual(pool.navigate(to: roster, canGrow: true, replaceCurrent: true), .load(hostId: 1, url: roster, create: false))
    }

    func testWithRoomAPageNotToBeKeptStillLeavesTheNextPageAWebViewOfItsOwn() {
        let pool = pool()
        visit(pool, leave)

        XCTAssertEqual(pool.navigate(to: roster, canGrow: true, replaceCurrent: true), .load(hostId: 2, url: roster, create: true))
    }

    func testAPageNotToBeKeptStillGoesBackToAPageThatIsLive() {
        let pool = pool(capacity: 2)
        visit(pool, leave)

        XCTAssertEqual(pool.back(canGrow: true, replaceCurrent: true), .show(hostId: main))
    }

    // MARK: - Back

    func testBackToAPageThatIsStillLiveJustShowsIt() {
        let pool = pool()
        visit(pool, leave)

        XCTAssertEqual(goBack(pool), .show(hostId: main))
    }

    func testBackToAPageWhoseWebViewWasReusedLoadsItAgain() {
        let pool = pool(capacity: 2)
        visit(pool, leave)
        visit(pool, roster)

        XCTAssertEqual(goBack(pool), .show(hostId: 1))
        XCTAssertEqual(goBack(pool), .load(hostId: main, url: "\(overview)?locale=en&time_format=12", create: false))
    }

    func testThereIsNothingToGoBackToFromTheFirstPage() {
        let pool = pool()

        XCTAssertFalse(pool.canGoBack)
        XCTAssertNil(goBack(pool))
    }

    func testAPageChangingInPlaceReplacesItsPlaceInTheStack() {
        let pool = pool()
        visit(pool, leave)
        pool.onPageChanged(1, url: "\(leave)/history")

        goBack(pool)

        XCTAssertFalse(pool.canGoBack)
    }

    // MARK: - Memory and reset

    func testTheHiddenPagesSeenLongestAgoAreDroppedFirstNeverMainOrTheOneOnScreen() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, roster)
        visit(pool, settings)

        XCTAssertEqual(pool.droppable(), [1, 2])
    }

    func testTheHiddenPageSeenLongestAgoIsDroppedFirstEvenWhenItWasOpenedLater() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, roster)
        goBack(pool)
        goBack(pool)

        // Leave was opened first, but roster was seen longer ago, before going back through leave.
        XCTAssertEqual(pool.droppable(), [2, 1])
    }

    func testADroppedPageLoadsAgainNextTime() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, roster)
        pool.drop(1)

        guard case .load = visit(pool, leave) else { return XCTFail("expected a load") }
    }

    func testSigningInLeavesOnlyMainWithNothingBehindIt() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, roster)

        pool.reset()

        XCTAssertEqual(pool.currentHostId, main)
        XCTAssertEqual(pool.livePages.map(\.hostId), [main])
        XCTAssertFalse(pool.canGoBack)
    }

    func testASessionChangeKeepsOnlyThePageOnScreenAndMainWithNothingToGoBackTo() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, roster)
        visit(pool, settings)

        let dropped = pool.onSessionChanged()

        XCTAssertEqual(dropped, [1, 2])
        XCTAssertEqual(Set(pool.livePages.map(\.hostId)), [main, 3])
        XCTAssertNil(pool.urlOf(main))
        XCTAssertFalse(pool.canGoBack)
    }

    func testASessionChangeWhileOnMainKeepsMainAsItIs() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, overview)

        pool.onSessionChanged()

        XCTAssertTrue(samePage(pool.urlOf(main), overview))
    }
}

final class PagePoolLoadingStateTests: PagePoolStateTestCase {
    // MARK: - A page loading behind

    func testAPageLoadingBehindJoinsTheStackOnlyOnceItIsShown() {
        let pool = pool()

        _ = pool.navigate(to: leave, canGrow: true)

        XCTAssertEqual(pool.loadingHostId, 1)
        XCTAssertEqual(pool.settledStackEntries.count, 1)
    }

    func testBackWhileAPageLoadsBehindAbandonsItAndStaysPut() {
        let pool = pool()
        visit(pool, leave)
        _ = pool.navigate(to: roster, canGrow: true)

        XCTAssertEqual(pool.back(canGrow: true), .cancel(hostId: 2))
        XCTAssertNil(pool.loadingHostId)
        XCTAssertEqual(pool.stackEntries.map(\.hostId), [main, 1])
    }

    func testAnotherNavigationWhileAPageLoadsBehindAbandonsItFirst() {
        let pool = pool()
        _ = pool.navigate(to: leave, canGrow: true)

        XCTAssertEqual(pool.cancelPending(), 1)
        visit(pool, roster)

        XCTAssertEqual(pool.stackEntries.map { withoutQuery($0.url) }, [overview, roster])
    }

    func testThePageLoadingBehindIsNeverDroppedForMemory() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, overview)
        _ = pool.navigate(to: roster, canGrow: true)

        XCTAssertFalse(pool.droppable().contains(2))
    }

    func testTheStackKeepsOnlyTheMostRecentPages() {
        let pool = pool(capacity: 2)

        for index in 0..<(PagePoolRules.maxStack + 10) { visit(pool, "\(leave)?page=\(index)") }

        XCTAssertEqual(pool.stackEntries.count, PagePoolRules.maxStack)
        XCTAssertEqual(pool.stackEntries.last?.url, "\(leave)?page=\(PagePoolRules.maxStack + 9)", "the newest page is kept")
        XCTAssertEqual(pool.stackEntries.first?.url, "\(leave)?page=10", "the oldest pages go")
    }

    func testAVisitBeforeTheFirstPageReportsInStillLeavesThatPageToGoBackTo() {
        let pool = PagePoolState(mainHostId: main, pageHostIds: pageHostIds)
        pool.startStack(with: main, url: overview)

        _ = pool.navigate(to: leave, canGrow: true)
        pool.onShown(1, at: tick())

        XCTAssertEqual(pool.back(canGrow: true), .show(hostId: main))
    }

    func testAnAbandonedLoadIsNotMistakenForThePageItWasHeadingTo() {
        let pool = pool()
        _ = pool.navigate(to: leave, canGrow: true)

        pool.cancelPending()

        XCTAssertNil(pool.urlOf(1))
    }

    func testAPageThatRedirectsWhileLoadingIsRecordedWhereItLanded() {
        let pool = pool()
        _ = pool.navigate(to: leave, canGrow: true)
        pool.onPageChanged(1, url: "\(leave)/requests")
        pool.onShown(1, at: tick())
        visit(pool, roster)

        XCTAssertEqual(pool.back(canGrow: true), .show(hostId: 1))
    }

    func testAPageThatRedirectsBackToThePageBelowWhileLoadingIsOnTheStackOnce() {
        let pool = pool()
        visit(pool, roster)

        let hostId = openSettlingOn(pool, leave, landing: roster)

        XCTAssertEqual(pool.stackEntries.map { withoutQuery($0.url) }, [overview, roster])
        XCTAssertEqual(pool.stackEntries.last?.hostId, hostId)
        XCTAssertEqual(pool.back(canGrow: true), .show(hostId: main), "back leaves roster")
    }

    func testGoingToThePageOnScreenAfterItsAddressWasForgottenDoesNotPutItOnTheStackTwice() {
        let pool = pool()
        // Main with no address, as after it lost its page, loads again when its page is gone to.
        pool.forget(main)

        _ = pool.navigate(to: overview, canGrow: true)

        XCTAssertEqual(pool.stackEntries.map { withoutQuery($0.url) }, [overview], "not twice, even while it loads")
        XCTAssertEqual(pool.stackEntries.last?.hostId, pool.loadingHostId)
    }

    func testTappingThePageOnScreenAgainAfterItForgotItsAddressDoesNotPutItOnTheStackTwice() {
        let pool = pool()
        visit(pool, roster)
        // As when the page on screen is marked skip: its address goes, so going there loads it again.
        pool.forget(pool.currentHostId)

        _ = pool.navigate(to: roster, canGrow: true)

        XCTAssertEqual(pool.stackEntries.map { withoutQuery($0.url) }, [overview, roster], "not twice, even while it loads")
        XCTAssertEqual(pool.stackEntries.last?.hostId, pool.loadingHostId)
    }

    func testAPageLoadingBehindThatOnlyPassesThroughThePageBelowLeavesItOnTheStack() {
        let pool = pool()
        visit(pool, roster)
        let loading = pool.navigate(to: leave, canGrow: true)!.hostId

        pool.onPageChanged(loading, url: roster)
        pool.onPageChanged(loading, url: settings)
        pool.onShown(loading, at: tick())

        XCTAssertEqual(pool.stackEntries.map { withoutQuery($0.url) }, [overview, roster, settings])
    }

    func testCancellingAPageThatRedirectedBackToThePageBelowPutsTheStackBack() {
        let pool = pool()
        visit(pool, roster)
        let rosterHost = pool.currentHostId
        _ = pool.navigate(to: leave, canGrow: true)
        pool.onPageChanged(pool.loadingHostId!, url: roster)

        pool.cancelPending()

        XCTAssertEqual(pool.stackEntries.map(\.hostId), [main, rosterHost])
    }

    func testAFormThatLandsBackOnThePageBelowDoesNotPutItOnTheStackTwice() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, "\(leave)/new")

        pool.onPageChanged(pool.currentHostId, url: leave)

        XCTAssertEqual(pool.stackEntries.map { withoutQuery($0.url) }, [overview, leave])
    }

    func testCancellingALoadAfterBackPutsEveryEntryBackAsItWas() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, roster)
        pool.drop(1)
        let before = pool.stackEntries

        let action = pool.back(canGrow: true)
        pool.cancelPending()

        guard case .load = action else { return XCTFail("expected a load") }
        XCTAssertEqual(pool.stackEntries, before)
    }

    // MARK: - Callbacks from earlier loads

    func testAFailureOfThePageAReusedNavigatorHeldStillCountsAsThatPagesOnceTheNewLoadHasStarted() {
        let pool = pool(capacity: 2)
        _ = pool.navigate(to: leave, canGrow: true)
        abandonAndLoad(pool, roster)
        pool.onLoadStarted(hostId: 1, token: pool.loadToken!)

        XCTAssertTrue(pool.isPreviousPageFailure(hostId: 1, url: leave))
        XCTAssertFalse(pool.isPreviousPageFailure(hostId: 1, url: roster))
    }

    func testANewNavigatorHasNoEarlierPageToBlameAFailureOn() {
        let pool = pool()
        _ = pool.navigate(to: leave, canGrow: true)

        XCTAssertFalse(pool.loadReusesHost)
        XCTAssertFalse(pool.isPreviousPageFailure(hostId: 1, url: overview))
    }

    func testALateRenderOfAnAbandonedPageDoesNotTakeTheNewLoadsPlace() {
        let pool = pool(capacity: 2)
        _ = pool.navigate(to: leave, canGrow: true)
        abandonAndLoad(pool, roster)

        pool.onPageChanged(1, url: leave)

        XCTAssertTrue(pool.isStaleRender(hostId: 1, url: leave))
        XCTAssertEqual(pool.urlOf(1), roster)
        XCTAssertEqual(pool.stackEntries.last?.url, roster)
    }

    func testALateRenderOfThePageAReusedNavigatorLastShowedIsNotTakenForTheNewLoad() {
        let pool = pool(capacity: 2)
        visit(pool, leave)
        visit(pool, overview)

        _ = pool.navigate(to: roster, canGrow: true)

        XCTAssertEqual(pool.loadingHostId, 1)
        XCTAssertTrue(pool.isStaleRender(hostId: 1, url: leave))
    }

    func testALateRenderOfAForgottenMainIsNotTakenForTheLoadThatReusesIt() {
        // Main asked not to be kept, so its address was forgotten, but it still shows the old page.
        let pool = pool(capacity: 2)
        visit(pool, leave)
        pool.forget(main)

        _ = pool.navigate(to: roster, canGrow: true)
        pool.onPageChanged(main, url: overview)

        XCTAssertEqual(pool.loadingHostId, main)
        XCTAssertTrue(pool.isStaleRender(hostId: main, url: overview))
        XCTAssertEqual(pool.stackEntries.last?.url, roster)
    }

    func testALateRenderOfMainForgottenAtASessionChangeIsNotTakenForTheLoadThatReusesIt() {
        let pool = pool(capacity: 2)
        visit(pool, leave)
        _ = pool.onSessionChanged()

        _ = pool.navigate(to: roster, canGrow: true)
        pool.onPageChanged(main, url: overview)

        XCTAssertEqual(pool.loadingHostId, main)
        XCTAssertTrue(pool.isStaleRender(hostId: main, url: overview))
        XCTAssertEqual(pool.stackEntries.last?.url, roster)
    }

    func testTheNewLoadLandingSomewhereElseAfterARedirectIsStillItsOwn() {
        let pool = pool(capacity: 2)
        _ = pool.navigate(to: leave, canGrow: true)
        abandonAndLoad(pool, roster)

        pool.onPageChanged(1, url: "\(roster)/week")

        XCTAssertFalse(pool.isStaleRender(hostId: 1, url: "\(roster)/week"))
        XCTAssertEqual(pool.stackEntries.last?.url, "\(roster)/week")
    }

    func testARedirectBackToThePageAReusedNavigatorHeldCountsOnceTheNewLoadHasStarted() {
        let pool = pool(capacity: 2)
        visit(pool, leave)
        XCTAssertEqual(pool.navigate(to: roster, canGrow: true), .load(hostId: main, url: roster, create: false))

        pool.onLoadStarted(hostId: main, token: pool.loadToken!)
        pool.onPageChanged(main, url: overview)

        XCTAssertFalse(pool.isStaleRender(hostId: main, url: overview))
        XCTAssertEqual(pool.urlOf(main), overview)
        XCTAssertEqual(pool.stackEntries.last?.url, overview)
    }

    func testAStartReportedByAnAbandonedLoadLeavesTheNewLoadWaryOfThePageBefore() {
        let pool = pool(capacity: 2)
        _ = pool.navigate(to: leave, canGrow: true)
        let abandoned = pool.loadToken!
        abandonAndLoad(pool, roster)

        pool.onLoadStarted(hostId: 1, token: abandoned)

        XCTAssertTrue(pool.isStaleRender(hostId: 1, url: leave))
    }

    func testANewWebViewHasNoEarlierPageToMistakeForItsLoad() {
        let pool = pool()
        _ = pool.navigate(to: leave, canGrow: true)
        pool.cancelPending()
        pool.drop(1)

        _ = pool.navigate(to: roster, canGrow: true)

        XCTAssertFalse(pool.isStaleRender(hostId: 1, url: leave))
    }
}
