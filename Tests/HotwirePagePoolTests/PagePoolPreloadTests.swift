import HotwireNative
import WebKit
import XCTest

@testable import HotwirePagePool

final class PagePoolPreloadStateTests: PagePoolStateTestCase {
    func testOfThePagesBackCantReachOneKeptLongerSuchAsATabIsReusedAndDroppedOnlyAfterTheOthers() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, roster)
        visit(pool, settings)
        _ = goBack(pool)
        _ = goBack(pool)
        pool.keptLonger = { $0 == 2 }

        XCTAssertEqual(pool.droppable(), [3, 2], "roster was seen longer ago, but is kept longer")
        XCTAssertEqual(
            pool.navigate(to: "\(overview)/x", canGrow: false), .load(hostId: 3, url: "\(overview)/x", create: false),
            "settings goes first, roster is kept longer, and main is where back goes"
        )
    }

    func testAPageBackCanReachIsKeptOverOneItCantAndThoseBackCanReachGoOldestFirstTabOrNot() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, roster)
        visit(pool, settings)
        pool.keptLonger = { $0 == self.main }

        XCTAssertEqual(pool.droppable(), [1, 2], "back reaches both, and leave was seen longest ago")
        XCTAssertEqual(
            pool.navigate(to: "\(overview)/x", canGrow: false), .load(hostId: main, url: "\(overview)/x", create: false),
            "main is a tab, but back would reach it last"
        )
    }

    func testATabLoadedWhileQuietAndSentOnToTodayAsTheRosterTabIsStillCountsAsAPageBackCanReach() throws {
        let pool = pool(capacity: 5)
        let tab = "https://app.example.com/app/schedules/team"
        _ = pool.warmSpare(spare)
        let tabHost = try XCTUnwrap(pool.preload(tab))
        // It lands out of sight, so the back stack never hears where it ended up.
        pool.onPageChanged(tabHost, url: "\(tab)/2026-10-27?location=1")
        XCTAssertEqual(pool.navigate(to: tab, canGrow: true), .show(hostId: tabHost))
        pool.onShown(tabHost, at: tick())
        visit(pool, leave)
        visit(pool, settings)
        pool.keptLonger = { $0 == self.main }

        XCTAssertEqual(
            pool.navigate(to: "\(overview)/x", canGrow: false), .load(hostId: main, url: "\(overview)/x", create: false),
            "the roster is where back goes next but one, so main, which back reaches last, makes way"
        )
    }

    func testATabBackCantReachMakesWayBeforeAPageItCan() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, roster)
        _ = goBack(pool)
        visit(pool, settings)
        pool.keptLonger = { $0 == 2 }

        XCTAssertEqual(pool.droppable().first, 2, "roster is a tab, but back no longer reaches it; leave it does")
    }

    let spare = "https://app.example.com/app/page_pool/spare"

    func testAListedPageLoadsWithinTheSpareOnceItHasStartedAndGoingThereShowsIt() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        XCTAssertEqual(pool.preload(roster), 1)
        XCTAssertNil(pool.warmHostId, "the next spare starts afresh")
        XCTAssertEqual(pool.navigate(to: roster, canGrow: true), .show(hostId: 1))
    }

    func testASpareStillStartingIsntGivenToAListedPage() {
        let pool = pool()
        _ = pool.warmSpare(spare)
        pool.isStarted = { _ in false }

        XCTAssertNil(pool.preload(roster))
        XCTAssertEqual(pool.warmHostId, 1)
    }

    func testAListedPageThatSendsItselfOnToTodayInASecondVisitOutOfSightIsStillFoundByItsTab() throws {
        let pool = pool()
        let timesheets = "https://app.example.com/app/timesheets/me"
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(timesheets))

        pool.onPageChanged(tab, url: spare)
        pool.onPageChanged(tab, url: timesheets)
        pool.onPageChanged(tab, url: "\(timesheets)/2026-10-28")

        XCTAssertEqual(pool.navigate(to: timesheets, canGrow: true), .show(hostId: tab))
    }

    func testAListedPageSentElsewhereOutOfSightAfterItLandedNoLongerAnswersToItsTab() throws {
        let pool = pool()
        let roster = "https://app.example.com/app/schedules/me"
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(roster))
        pool.onPageChanged(tab, url: "\(roster)/2026-10-28")

        pool.onPageChanged(tab, url: "https://app.example.com/app/leave")

        XCTAssertNotEqual(pool.navigate(to: roster, canGrow: true), .show(hostId: tab))
    }

    func testNothingIsPreloadedBeforeTheSpareWhichEveryOtherNewPageNeeds() {
        let pool = pool()

        XCTAssertNil(pool.preload(roster))
    }

    func testPagesArePreloadedOnlyWhileThereIsRoomForThemAndTheSpare() {
        let pool = pool(capacity: 3)
        _ = pool.warmSpare(spare)
        XCTAssertEqual(pool.preload(roster), 1)
        _ = pool.warmSpare(spare)

        XCTAssertNil(pool.preload(settings), "no room for it and the next spare")
    }

    func testAPageAlreadyLiveIsNotPreloadedAgain() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        XCTAssertNil(pool.preload(overview))
    }

    func testATapThatTakesTheNavigatorOfAPageLoadedAheadWhichNobodySawSaysThatPageMayLoadAheadAgain() throws {
        let pool = pool()
        pool.growsThroughSpare = true
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(roster))
        var loadAgain: [String] = []
        pool.onUnseenReused = { loadAgain.append($0) }

        XCTAssertEqual(pool.navigate(to: leave, canGrow: true), .load(hostId: tab, url: leave, create: false))
        XCTAssertEqual(loadAgain, [roster])
    }

    func testATabTakenOverWhileLoadingAheadHasItsLateReportsCheckedButShowsNoOtherPageSoItCanComeForwardOnTime() throws {
        let pool = pool()
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(roster))

        pool.takeOverLoadAhead(tab, url: roster)

        XCTAssertTrue(pool.loadReusesHost, "the spare's own late report isn't taken for the tab")
        XCTAssertFalse(pool.loadShowsAnotherPage)
    }

    func testBackToATabStillLoadingAheadTakesOverItsLoadAndCancellingItPutsThePageOnScreenBackOnTop() throws {
        let pool = pool()
        visit(pool, roster)
        visit(pool, settings)
        let onScreen = pool.currentHostId
        pool.drop(1)
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(roster))
        XCTAssertEqual(pool.backTo, roster, "precondition: back goes to roster")

        pool.takeOverLoadAhead(tab, url: roster, goingBack: true)

        XCTAssertEqual(pool.currentHostId, onScreen)
        XCTAssertEqual(pool.loadingHostId, tab)
        XCTAssertEqual(pool.stackEntries.map { $0.url.components(separatedBy: "?")[0] }, [overview, roster])
        XCTAssertEqual(pool.stackEntries.last?.hostId, tab)
        XCTAssertNil(pool.backTo, "back now cancels the load")
        pool.cancelPending()
        XCTAssertEqual(pool.stackEntries.map { $0.url.components(separatedBy: "?")[0] }, [overview, roster, settings])
    }

    func testALateReportFromTheSparesPageIsIgnoredOnceATapReusesTheTabLoadingAheadInItEvenAfterTheTapsVisitStarted() throws {
        let pool = pool()
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(roster))
        XCTAssertEqual(pool.navigate(to: leave, canGrow: false), .load(hostId: tab, url: leave, create: false), "precondition: leave reuses the tab")
        let token = try XCTUnwrap(pool.loadToken)
        pool.onLoadStarted(hostId: tab, token: token)

        pool.onPageChanged(tab, url: spare)

        XCTAssertTrue(pool.isSpareReport(tab, url: spare))
        XCTAssertEqual(pool.stackEntries.last?.url, leave)
        XCTAssertEqual(pool.urlOf(tab), leave)
    }

    func testATabLoadedAheadRemembersTheListedPageEvenWhenTheSiteSendsItElsewhere() {
        let pool = pool()
        _ = pool.warmSpare(spare)
        _ = pool.preload(roster)
        let login = "https://app.example.com/login"

        pool.onPageChanged(1, url: login)
        pool.onPageChanged(1, url: "\(login)/sso")

        XCTAssertNil(pool.pageIn(1)?.openedFor, "precondition: it no longer answers to roster")
        XCTAssertEqual(pool.pageIn(1)?.loadedAheadFor, roster, "so a failure still counts against roster")
    }

    func testNoPageCountsAsUnderTheSitesRootButTheRootItself() {
        XCTAssertTrue(isUnder("https://app.example.com/", "https://app.example.com"))
        XCTAssertFalse(isUnder("https://app.example.com/app/leave", "https://app.example.com/"))
    }

    func testAPreloadedPageIsUnseenUntilItIsFirstShown() {
        let pool = pool()
        _ = pool.warmSpare(spare)
        _ = pool.preload(roster)

        XCTAssertTrue(pool.isUnseen(1))
        visit(pool, roster)
        XCTAssertFalse(pool.isUnseen(1))
        XCTAssertFalse(pool.isUnseen(main))
    }

    func testAPreloadedPageTheUserNeverSawIsTheFirstToGoWhenMemoryRunsLow() {
        let pool = pool()
        visit(pool, leave)
        visit(pool, overview)
        _ = pool.warmSpare(spare)

        XCTAssertEqual(pool.preload(roster), 2)
        XCTAssertEqual(pool.droppable(), [2, 1])
    }

}

final class PagePreloadsTests: SiteTestCase {
    private let overview = "https://app.example.com/app/overview"
    private let roster = "https://app.example.com/app/schedules/me"

    func testTheNextPageToLoadIsTheFirstListedThatIsntLiveAlready() {
        let preloads = PagePreloads()
        preloads.set([overview, roster])

        XCTAssertEqual(preloads.next { $0 == self.overview }, roster)
    }

    func testEachPageIsLoadedOnceASessionEvenOnceItHasGoneAgain() {
        let preloads = PagePreloads()
        preloads.set([roster])

        preloads.loading(roster)

        XCTAssertNil(preloads.next { _ in false })
    }

    func testANewListReplacesTheOldOne() {
        let preloads = PagePreloads()
        preloads.set([roster])

        preloads.set([overview])

        XCTAssertEqual(preloads.next { _ in false }, overview)
    }

    func testANewSessionStartsWithNoListAndEveryPageWorthLoadingAgain() {
        let preloads = PagePreloads()
        preloads.set([roster])
        preloads.loading(roster)

        preloads.forgetSession()

        XCTAssertNil(preloads.next { _ in false })
        preloads.set([roster])
        XCTAssertEqual(preloads.next { _ in false }, roster)
    }

    func testAPageThatFailedLoadsAgainOnlyOnceThePersonMovesOnAndAtMostThreeTimesASession() {
        let preloads = PagePreloads()
        preloads.set([roster])
        for tried in 1..<PagePoolRules.preloadTries {
            preloads.loading(roster)
            preloads.failed(roster)
            XCTAssertNil(preloads.next { _ in false }, "try \(tried) failed: not again until the person moves on")
            preloads.tryFailedAgain()
            XCTAssertEqual(preloads.next { _ in false }, roster, "try \(tried) failed: again once they have")
        }

        preloads.loading(roster)
        preloads.failed(roster)
        preloads.tryFailedAgain()

        XCTAssertNil(preloads.next { _ in false }, "no more that session")
    }

    func testMovingOnDoesntLoadAgainAPageThatLoadedFine() {
        let preloads = PagePreloads()
        preloads.set([roster])
        preloads.loading(roster)

        preloads.tryFailedAgain()

        XCTAssertNil(preloads.next { _ in false })
    }

    func testANewSessionGivesAPageThatFailedItsThreeTriesAgain() {
        let preloads = PagePreloads()
        preloads.set([roster])
        for _ in 0..<PagePoolRules.preloadTries {
            preloads.loading(roster)
            preloads.failed(roster)
            preloads.tryFailedAgain()
        }

        preloads.forgetSession()
        preloads.set([roster])
        preloads.loading(roster)
        preloads.failed(roster)
        preloads.tryFailedAgain()

        XCTAssertEqual(preloads.next { _ in false }, roster)
    }
}

final class PagePoolPreloadTests: PagePoolTestCase {
    override var keepsSpare: Bool { true }

    override func setUp() {
        super.setUp()
        // A spare that has landed has Turbo ready, so its visits start, as in the app.
        Hotwire.config.makeCustomWebView = { configuration in
            let webView = SpyWebView(frame: .zero, configuration: configuration)
            webView.reply = true
            return webView
        }
        pool.state.capacity = 4
    }

    func testATabLoadedAheadInASpareWithoutTurboReadyGoesRatherThanLoadUnmarked() {
        Hotwire.config.makeCustomWebView = { SpyWebView(frame: .zero, configuration: $0) }
        listingRosterAndLeave(ahead: false)

        XCTAssertFalse(pool.state.livePages.contains { $0.url == roster.absoluteString })
        XCTAssertTrue(recorded.contains { $0.hasPrefix("page loaded ahead couldn't be visited") }, "\(recorded)")
        assertEventually("a new spare to start in its place") { self.pool.state.warmHostId != nil }
        XCTAssertEqual(pool.outOfSight.starting, pool.state.warmHostId, "nothing waits on the page that was let go")
    }

    func testOnAnotherOriginTheSpareStartsOnTheAppsOwnOriginAndNothingListedIsLoaded() {
        let otherOverview = URL(string: "https://other.example.com/app/overview")!
        pool.onPageLanded(PagePool.mainNavigatorName, otherOverview)
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me /app/leave")
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }

        XCTAssertEqual(pool.navigator(for: 1).flatMap(screenURL(of:)), spare)

        spy(1)?.shownURL = spare
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()

        XCTAssertNil(pool.state.hiddenHostAt("https://other.example.com/app/schedules/me"))
        XCTAssertNil(pool.state.hiddenHostAt(roster.absoluteString))
        XCTAssertFalse(recorded.contains { $0.hasPrefix("page preloaded") }, "\(recorded)")
    }

    func testASpareThatEndedUpOnAnotherOriginIsntGivenAListedPageAndAnotherStartsOnTheAppsOriginStraightAway() throws {
        switchOn()
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        let oldSpare = try XCTUnwrap(pool.state.warmHostId)
        spy(oldSpare)?.shownURL = spare
        pool.onLoaded(pool.navigatorName(oldSpare), url: spare.absoluteString)
        drainMainQueue()

        spy(oldSpare)?.shownURL = URL(string: "https://other.example.com/login")!
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()

        XCTAssertTrue(recorded.contains { $0.hasPrefix("spare on another site, let go") }, "\(recorded)")
        XCTAssertNil(pool.state.hiddenHostAt(roster.absoluteString), "nothing tried to load it on the wrong site")
        assertEventually("a new spare to start") { self.pool.state.warmHostId != nil }
        let newSpare = try XCTUnwrap(pool.state.warmHostId)
        XCTAssertEqual(pool.navigator(for: newSpare).flatMap(screenURL(of:)), spare, "the new spare is on the app's origin")
    }

    func testASpareThatFailedIsTriedAgainOnceAnotherPageComesForward() throws {
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)
        drainMainQueue()
        let warm = try XCTUnwrap(pool.state.warmHostId, "a new spare started")
        pool.onLoadFailed(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()
        XCTAssertNil(pool.state.warmHostId, "precondition: the spare went")

        pool.navigate(roster)
        XCTAssertEqual(pool.state.currentHostId, 1, "precondition: roster came forward")

        assertEventually("a spare to be tried again") { self.pool.state.warmHostId != nil }
    }

    func testATabThatKeepsFailingToLoadAheadIsntLoadedAheadAgainThatSessionAfterItsLastTry() throws {
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        for tried in 1...PagePoolRules.preloadTries {
            assertEventually("try \(tried): a spare to start") { self.pool.state.warmHostId != nil }
            let warm = try XCTUnwrap(pool.state.warmHostId)
            pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
            assertEventually("try \(tried): roster to load ahead") { self.pool.state.hiddenHostAt(self.roster.absoluteString) != nil }
            let loading = try XCTUnwrap(pool.state.hiddenHostAt(roster.absoluteString))
            pool.onLoadFailed(pool.navigatorName(loading), url: roster.absoluteString)
            drainMainQueue()
            pool.navigate(overview)
            pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
            drainMainQueue()
        }

        assertEventually("a spare to start") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()

        XCTAssertNil(pool.state.hiddenHostAt(roster.absoluteString), "not after \(PagePoolRules.preloadTries) failures")
    }

    /// The site has the pool on, roster and leave are listed, and the spare has landed, so roster is loading within it.
    /// `ahead` is false for a spare whose visit ahead can't start.
    private func listingRosterAndLeave(ahead: Bool = true) {
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me /app/leave")
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        pool.onLoaded("page-0", url: spare.absoluteString)
        guard ahead else { return drainMainQueue() }
        assertEventually("roster to load ahead in the spare") { self.pool.state.hiddenHostAt(self.roster.absoluteString) != nil }
    }

    func testAListSplitAcrossLinesAsAMultiLineAttributeWritesItStillLoadsItsPages() {
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "\n  /app/schedules/me\n\t/app/leave\n")
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()

        XCTAssertEqual(pool.state.hiddenHostAt(roster.absoluteString), 1)
    }

    func testATabLoadedWhileQuietWhichBackCantReachMakesWayBeforeThePagesBackCanReach() {
        let profile = URL(string: "https://app.example.com/app/profile")!
        let settings = URL(string: "https://app.example.com/app/settings")!
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-0", url: roster.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-1", url: spare.absoluteString)
        pool.navigate(profile)
        pool.onLoaded("page-1", url: profile.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-2", url: spare.absoluteString)

        pool.navigate(settings)
        pool.onLoaded("page-2", url: settings.absoluteString)
        drainMainQueue()
        XCTAssertNil(pool.state.warmHostId, "the pool is full, so no spare")

        let tab = pool.state.hiddenHostAt(roster.absoluteString)

        pool.navigate(URL(string: "https://app.example.com/app/timesheets")!)

        XCTAssertEqual(pool.state.loadingHostId, tab, "the tab makes way, though it is kept longer, since back can't reach it")
        XCTAssertNotNil(pool.state.hiddenHostAt(profile.absoluteString), "profile is kept, since back goes there")
    }

    func testOnceTheSpareHasLandedTheFirstListedPageLoadsWithinItOutOfSightMarkedAsLoadedAhead() {
        listingRosterAndLeave()

        XCTAssertTrue(recorded.contains("page preloaded page=page-0 url=\(roster.absoluteString)"), "\(recorded)")
        let visit = spy(1)?.evaluated.last { $0.contains("visitLocationWithOptionsAndRestorationIdentifier") } ?? ""
        XCTAssertTrue(visit.contains("__pagePoolLoadingAhead = true"), visit)
        XCTAssertTrue(containers.starting === pool.navigator(for: 1)?.rootViewController, "in the window until it lands")
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertFalse(pool.state.canGoBack)
    }

    func testTheListedPagesLoadOneAtATimeEachOnceTheOneBeforeHasLandedThroughANewSpare() {
        listingRosterAndLeave()
        drainMainQueue()
        XCTAssertNil(pool.navigator(for: 2), "roster hasn't landed yet")

        pool.onLoaded("page-0", url: roster.absoluteString)
        assertEventually("a new spare to start") { self.pool.state.warmHostId == 2 }

        pool.onLoaded("page-1", url: spare.absoluteString)
        assertEventually("leave to load ahead in the new spare") {
            self.recorded.contains("page preloaded page=page-1 url=\(self.leave.absoluteString)")
        }
    }

    func testAPreloadedPageLeavesTheWindowOnceItHasLanded() {
        listingRosterAndLeave()
        pool.state.capacity = 2

        pool.onLoaded("page-0", url: roster.absoluteString)

        XCTAssertNil(containers.starting)
    }

    func testATabGivenUpOnWhileLoadingAheadGoesSoATapDoesntShowItHalfLoaded() {
        pool.outOfSight.giveUpAfter = 0.05
        listingRosterAndLeave()

        assertEventually("roster to be given up on") { self.pool.state.hiddenHostAt(self.roster.absoluteString) == nil }
        XCTAssertTrue(recorded.contains("gave up on a page starting out of sight page=page-0"), "\(recorded)")

        pool.navigate(roster)

        XCTAssertFalse(recorded.contains { $0.hasPrefix("kept page shown") }, "\(recorded)")
    }

    func testTheSparesOwnPageReportingLateIsntTheTabLoadedInItLanding() {
        listingRosterAndLeave()
        XCTAssertEqual(pool.outOfSight.starting, 1, "precondition: roster is loading ahead in the spare")

        pool.onLoaded("page-0", url: spare.absoluteString)

        XCTAssertEqual(pool.outOfSight.starting, 1)
        XCTAssertTrue(containers.starting === pool.navigator(for: 1)?.rootViewController, "still in the window")
    }

    func testTheSparesOwnPageReportingLateIsntTakenForTheTabLoadingAfreshInItAfterAFormWasSent() {
        listingRosterAndLeave()
        pool.onDataChanged(PagePool.mainNavigatorName)
        pool.navigate(roster)
        drainMainQueue()

        pool.onLoaded("page-0", url: spare.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen, as roster hasn't landed")
        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertEqual(pool.state.stackEntries.last?.url, roster.absoluteString)
    }

    func testTheSparesOwnPageReportingLateIsntTakenForAnotherPageATapLoadsInTheTabsWebView() {
        listingRosterAndLeave()
        pool.navigate(leave)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: leave loads in the web view roster had started")
        drainMainQueue()

        pool.onLoaded("page-0", url: spare.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen, as leave hasn't landed")
        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertEqual(pool.state.stackEntries.last?.url, leave.absoluteString)
    }

    func testBackToATabStillLoadingAheadLoadsItBehindWithTheSpinnerAndOnlyTellsItItsShownOnceItLands() throws {
        switchOn()
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        // Roster is seen, then Home again, and then memory takes roster back.
        pool.navigate(roster)
        let seen = try XCTUnwrap(pool.state.loadingHostId)
        pool.onLoaded(pool.navigatorName(seen), url: roster.absoluteString)
        drainMainQueue()
        pool.navigate(overview)
        pool.pages.drop(seen)
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        let warm = try XCTUnwrap(pool.state.warmHostId, "precondition: a spare has started")
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(roster.absoluteString), "precondition: roster is loading ahead")

        XCTAssertTrue(pool.back())

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen while roster lands")
        XCTAssertEqual(pool.state.loadingHostId, tab)
        XCTAssertTrue(host.isShowingLoading)
        XCTAssertFalse(spy(tab)?.evaluated.contains { $0.contains("__pagePoolShown") } ?? true, "not told it's shown before it has landed")

        pool.onLoaded(pool.navigatorName(tab), url: roster.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, tab)
        XCTAssertTrue(spy(tab)?.evaluated.contains(PageScripts.shown(firstShow: true)) ?? false, "the site is told it's shown, for what it held back")
        XCTAssertEqual(pool.state.stackEntries.map(\.url), [overview.absoluteString, roster.absoluteString])
    }

    func testGoingToAPreloadedPageShowsItStraightAway() {
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)

        pool.navigate(roster)

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertNil(pool.state.loadingHostId)
        XCTAssertTrue(spy(1)?.evaluated.contains { $0.contains("__pagePoolShown(true)") } ?? false, "seen for the first time")
    }

    func testAPageThatLoadedBehindIsToldItIsShownAsItComesForwardSoTheListItThenSendsIsTaken() throws {
        pool.state.capacity = 5
        switchOn()
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        let spareHost = try XCTUnwrap(pool.state.warmHostId)
        let name = pool.navigatorName(spareHost)
        pool.onLoaded(name, url: spare.absoluteString)
        drainMainQueue()
        pool.navigate(leave)
        XCTAssertEqual(pool.state.loadingHostId, spareHost, "precondition: leave loads behind, within the spare")
        // Sent as it loads, before it comes forward, so it isn't taken.
        deliver(["action": "preload", "paths": "/app/schedules/me"], from: name)

        pool.onLoaded(name, url: leave.absoluteString)
        assertEventually("leave to come forward") { self.pool.state.currentHostId == spareHost }
        XCTAssertEqual(spy(spareHost)?.evaluated.filter { $0.contains("__pagePoolShown") }, [PageScripts.shown(firstShow: false)])
        deliver(["action": "preload", "paths": "/app/schedules/me"], from: name)
        assertEventually("a new spare to start") { self.pool.state.warmHostId != nil }
        let next = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(next), url: spare.absoluteString)

        assertEventually("roster to load ahead") { self.pool.state.hiddenHostAt(self.roster.absoluteString) != nil }
    }

    func testATabTappedWhileStillLoadingAheadLoadsBehindWithTheSpinnerAndComesForwardOnceItLands() {
        listingRosterAndLeave()

        pool.navigate(roster)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen while roster lands")
        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertTrue(host.isShowingLoading)

        pool.onLoaded("page-0", url: roster.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertTrue(
            spy(1)?.evaluated.contains("window.__pagePoolShown && window.__pagePoolShown(true)") ?? false,
            "told it's shown for the first time, so it fetches what the site held back while it loaded ahead"
        )
    }

    func testATabTappedWhileStillLoadingAheadThenLeftForAnotherTapGivesThatTapItsWebView() {
        listingRosterAndLeave()
        pool.navigate(roster)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: roster loads behind")

        pool.navigate(leave)

        XCTAssertEqual(pool.state.loadingHostId, 1, "leave loads in the web view roster had started")
        XCTAssertEqual(pool.state.loadingURL, leave.absoluteString)
    }

    func testATabTappedWhileLoadingAheadJustAfterAFormWasSentLoadsAfreshBehindHomeInTheSameWebView() {
        listingRosterAndLeave()
        pool.onDataChanged(PagePool.mainNavigatorName)

        pool.navigate(roster)
        drainMainQueue()

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen")
        XCTAssertEqual(pool.state.loadingHostId, 1, "roster loads behind, in the web view it was loading ahead in")
        let visit = spy(1)?.evaluated.last { $0.contains("visitLocationWithOptionsAndRestorationIdentifier") } ?? ""
        XCTAssertTrue(visit.contains("__pagePoolLoadingAhead = false"), "no longer marked as loaded ahead: \(visit)")
    }

    func testATabTakenOverWhileStillLoadingComesForwardOnceTheLoadTimeoutPassesAndIsToldItsShownOnceItLands() {
        pool.loadTimeout = 0.05
        listingRosterAndLeave()
        pool.navigate(roster)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: roster loads behind")

        assertEventually("roster to come forward once its timeout runs out") { self.pool.state.currentHostId == 1 }
        XCTAssertFalse(spy(1)?.evaluated.contains { $0.contains("__pagePoolShown") } ?? true, "not while its web view still holds the spare")

        pool.onLoaded("page-0", url: roster.absoluteString)

        XCTAssertTrue(spy(1)?.evaluated.contains(PageScripts.shown(firstShow: true)) ?? false, "the site is told it's shown, for what it held back")
    }

    func testATabTakenOverThatCameForwardIsStillToldItsShownAfterAnotherLoadIsGivenUpOn() {
        pool.loadTimeout = 0.05
        listingRosterAndLeave()
        pool.navigate(roster)
        assertEventually("roster to come forward once its timeout runs out") { self.pool.state.currentHostId == 1 }

        pool.navigate(leave)
        XCTAssertNotNil(pool.state.loadingHostId, "precondition: leave loads behind roster")
        pool.cancelLoad()
        pool.onLoaded("page-0", url: roster.absoluteString)

        XCTAssertTrue(spy(1)?.evaluated.contains(PageScripts.shown(firstShow: true)) ?? false)
    }

    func testALateFailureOfTheSparesOwnPageDoesntDropTheTabNowLoadingInIt() {
        listingRosterAndLeave()
        XCTAssertEqual(pool.state.hiddenHostAt(roster.absoluteString), 1, "precondition: roster is loading ahead in the spare")

        pool.onLoadFailed("page-0", url: spare.absoluteString)

        XCTAssertEqual(pool.state.hiddenHostAt(roster.absoluteString), 1)
    }

    func testATabLoadingAheadWhoseWebViewATapTakesLoadsAheadAgainOnceThereIsASpare() throws {
        listingRosterAndLeave()
        pool.navigate(leave)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: leave loads in the web view roster had started")
        pool.onLoaded("page-0", url: leave.absoluteString)
        drainMainQueue()

        let warm = try XCTUnwrap(pool.state.warmHostId, "a new spare starts")
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()

        XCTAssertNotNil(pool.state.hiddenHostAt(roster.absoluteString), "roster is loading ahead again \(recorded)")
    }

    func testALateRefusalOfAVisitAheadLeavesTheTapThatTookItsWebViewAlone() throws {
        // Turbo isn't ready, and the page answers a moment later.
        Hotwire.config.makeCustomWebView = { configuration in
            let webView = SpyWebView(frame: .zero, configuration: configuration)
            webView.holdsAnswers = true
            return webView
        }
        listingRosterAndLeave()
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(roster.absoluteString))
        pool.navigate(leave)
        XCTAssertEqual(pool.state.loadingHostId, tab, "precondition: leave reuses the web view roster was loading ahead in")

        try XCTUnwrap(spy(tab)).answerHeldScripts()

        XCTAssertFalse(recorded.contains { $0.hasPrefix("tapped page loaded in full") }, "\(recorded)")
        XCTAssertEqual(pool.state.loadingURL, leave.absoluteString)
    }

    func testATabTappedJustAsItsVisitAheadIsRefusedLoadsInFullStraightAway() throws {
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        let tab = try XCTUnwrap(spy(1), "the spare has started")
        tab.reply = false
        tab.holdsAnswers = true
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()
        pool.navigate(roster)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: roster was taken over while its visit was asked for")

        tab.answerHeldScripts()

        XCTAssertEqual(pool.navigator(for: 1).flatMap(screenURL(of:)), roster, "Hotwire loads it in full")
        XCTAssertEqual(pool.state.loadingHostId, 1, "behind the spinner, as any tapped page")
        XCTAssertTrue(host.isShowingLoading)
    }

    func testATabTappedWhileStillLoadingAheadThenLeftWithBackGoesAndLoadsAheadAgain() throws {
        listingRosterAndLeave()
        pool.navigate(roster)

        XCTAssertTrue(pool.back())
        drainMainQueue()

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertFalse(pool.state.livePages.contains { $0.hostId == 1 }, "the tab nobody saw goes")
        let warm = try XCTUnwrap(pool.state.warmHostId, "a new spare starts in its place")
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()
        XCTAssertTrue(pool.state.livePages.contains { $0.url == roster.absoluteString }, "roster is loading ahead again \(recorded)")
    }

    func testTurboAskingATabLoadedAheadToReloadFromScratchLetsItGo() {
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)

        pool.onPageInvalidated("page-0", url: roster.absoluteString)

        XCTAssertFalse(pool.state.livePages.contains { $0.url == roster.absoluteString })
    }

    func testATabThatFailsToLoadAheadLoadsAgainOnlyOnceThePersonMovesOn() throws {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()
        XCTAssertTrue(pool.state.livePages.contains { $0.url == roster.absoluteString }, "precondition: roster is loading ahead")

        pool.onLoadFailed("page-0", url: roster.absoluteString)
        drainMainQueue()
        XCTAssertFalse(pool.state.livePages.contains { $0.url == roster.absoluteString })
        let warm = try XCTUnwrap(pool.state.warmHostId, "a new spare starts in its place")
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        clock += 60 * 60
        pool.outOfSight.whenQuiet()
        drainMainQueue()
        XCTAssertFalse(pool.state.livePages.contains { $0.url == roster.absoluteString }, "not again, however long it has been")
        XCTAssertNil(pool.outOfSight.lookAgainAt, "nothing is timed to try again")
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        drainMainQueue()
        XCTAssertFalse(pool.state.livePages.contains { $0.url == roster.absoluteString }, "nor once the page on screen loads again, as a live update makes it")

        pool.navigate(overview)
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)

        assertEventually("roster to load ahead again") { self.pool.state.livePages.contains { $0.url == self.roster.absoluteString } }
    }

    func testTurboAskingThePageLoadingBehindToReloadFromScratchKeepsItLoadingAtThePageThePoolSentItTo() {
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-1", url: spare.absoluteString)
        let settings = URL(string: "https://app.example.com/app/settings")!
        pool.navigate(settings)
        guard let loading = pool.state.loadingHostId else { return XCTFail("nothing loading") }

        pool.onPageInvalidated(pool.navigatorName(loading), url: spare.absoluteString)

        XCTAssertEqual(pool.state.loadingHostId, loading)
        XCTAssertTrue(recorded.contains { $0.hasPrefix("page's scripts changed, loaded again") && $0.contains("/app/settings") }, "\(recorded)")
    }

    func testOnlyTheAppsOwnPagesAreLoaded() {
        switchOn()
        pool.onPreloadsListed(
            PagePool.mainNavigatorName,
            paths: "/admin/dashboard //evil.example.com/app/leave https://evil.example.com/app/leave"
        )
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()

        XCTAssertEqual(pool.state.warmHostId, 1, "the spare stays a spare")
    }

    func testOnlyPagesInTheSitesScopeAreLoaded() {
        PagePoolSettings.read(#"{"scope":"/portal/","sparePath":"/app/page_pool/spare"}"#)
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()

        XCTAssertEqual(pool.state.warmHostId, 1, "the spare stays a spare")
        XCTAssertNil(pool.state.hiddenHostAt(roster.absoluteString))
    }

    func testAListFromAPageOutOfSightIsIgnored() {
        switchOn()
        pool.onPreloadsListed("page-0", paths: "/app/schedules/me")
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()

        XCTAssertEqual(pool.state.warmHostId, 1, "the spare stays a spare")
    }

    func testAPreloadedPageThatFailsGoesRatherThanShowItsErrorWhenTheUserGetsThere() {
        listingRosterAndLeave()

        pool.onLoadFailed("page-0", url: roster.absoluteString)

        XCTAssertFalse(pool.state.livePages.contains { $0.url == roster.absoluteString })
        XCTAssertEqual(host.failed, [])
        XCTAssertFalse(pool.isHeld("page-0"), "so the scene shows no error on it")

        // Hotwire's error screen going up on the page that went is ignored.
        pool.onErrorShown("page-0")
        XCTAssertFalse(pool.showingError.contains(1))
    }

    private final class HotwireNavigation: NSObject, WKNavigationDelegate {
        private(set) var processEnded = 0

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { processEnded += 1 }
    }

    func testATabLoadedAheadWhoseWebViewEndsGoesRatherThanLoadAgainUnmarked() throws {
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(roster.absoluteString))
        let webView = try XCTUnwrap(spy(tab))
        let hotwire = HotwireNavigation()
        webView.navigationDelegate = hotwire

        try XCTUnwrap(webView.relay).webViewWebContentProcessDidTerminate(webView)

        XCTAssertEqual(hotwire.processEnded, 0, "Hotwire isn't asked to load it again")
        assertEventually("the tab to go") { self.pool.state.hiddenHostAt(self.roster.absoluteString) == nil }
    }

    func testATabLoadedAheadWhoseWebViewHotwireRebuiltGoes() throws {
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(roster.absoluteString))

        pool.noteSessionWebView(SpyWebView(frame: .zero, configuration: WKWebViewConfiguration()), of: tab)

        assertEventually("the tab to go") { self.pool.state.hiddenHostAt(self.roster.absoluteString) == nil }
    }

    func testATabWhoseWebViewEndedThenTakenForAnotherPageIsLeftToThatPage() throws {
        listingRosterAndLeave()
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(roster.absoluteString))
        let webView = try XCTUnwrap(spy(tab))
        webView.navigationDelegate = HotwireNavigation()

        try XCTUnwrap(webView.relay).webViewWebContentProcessDidTerminate(webView)
        pool.navigate(leave)
        XCTAssertEqual(pool.state.loadingHostId, tab, "precondition: leave reuses the web view roster was loading ahead in")
        drainMainQueue()
        let before = webView.evaluated.count
        pool.onLoaded(pool.navigatorName(tab), url: spare.absoluteString)

        XCTAssertFalse(webView.evaluated.dropFirst(before).contains { $0.isVisit(to: "leave") }, "leave's own visit loads it, not a reload as well")
    }

    func testATabTappedJustAsItsWebViewEndsIsLoadedAgainAndSentToThePageTapped() throws {
        listingRosterAndLeave()
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(roster.absoluteString))
        let webView = try XCTUnwrap(spy(tab))
        let hotwire = HotwireNavigation()
        webView.navigationDelegate = hotwire

        try XCTUnwrap(webView.relay).webViewWebContentProcessDidTerminate(webView)
        pool.navigate(roster)
        drainMainQueue()
        XCTAssertEqual(pool.state.loadingHostId, tab, "the tap took the tab over, so it stays")
        let before = webView.evaluated.count
        pool.onLoaded(pool.navigatorName(tab), url: spare.absoluteString)

        XCTAssertTrue(webView.evaluated.dropFirst(before).contains { $0.isVisit(to: "schedules/me") }, "sent back to roster once loaded again")
    }

    func testATabWhoseWebViewEndedIsntLoadedAheadAgainThatSession() throws {
        pool.outOfSight.memoryRest = 0.05
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(roster.absoluteString))
        let webView = try XCTUnwrap(spy(tab))
        webView.navigationDelegate = HotwireNavigation()
        try XCTUnwrap(webView.relay).webViewWebContentProcessDidTerminate(webView)
        assertEventually("the tab to go") { self.pool.state.hiddenHostAt(self.roster.absoluteString) == nil }

        pool.navigate(overview)
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        assertEventually("a spare to start once memory has rested") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()

        XCTAssertNil(pool.state.hiddenHostAt(roster.absoluteString), "memory took it back, so it isn't loaded again")
        XCTAssertNotNil(pool.state.hiddenHostAt(leave.absoluteString), "the next listed page loads instead")
    }

    func testAPageMemoryTookBackIsNotLoadedAgainThatSession() throws {
        pool.outOfSight.memoryRest = 0.05
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-1", url: spare.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-1", url: leave.absoluteString)

        pool.onMemoryWarning()
        assertEventually("a spare to start once memory has rested") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()

        XCTAssertTrue(pool.state.warmHostId == warm, "the spare stays a spare")
        XCTAssertFalse(pool.state.livePages.contains { $0.url == roster.absoluteString || $0.url == leave.absoluteString })
    }

    func testAChangeInHowEveryPageLooksLetsTheHiddenTabsGoAndTheyLoadAheadAgain() throws {
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-1", url: spare.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-1", url: leave.absoluteString)
        drainMainQueue()
        XCTAssertNotNil(pool.state.hiddenHostAt(roster.absoluteString), "precondition: roster was loaded ahead")

        pool.onLookChanged(PagePool.mainNavigatorName)
        XCTAssertFalse(pool.state.livePages.contains { $0.url == roster.absoluteString || $0.url == leave.absoluteString }, "the old look's pages have gone")
        assertEventually("a new spare to start") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)

        assertEventually("roster to load ahead again") { self.pool.state.hiddenHostAt(self.roster.absoluteString) != nil }
    }

    func testOnlyThePageOnScreenCanSayEveryPagesLookChanged() throws {
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)
        drainMainQueue()
        let rosterHost = try XCTUnwrap(pool.state.hiddenHostAt(roster.absoluteString), "precondition: roster was loaded ahead")

        pool.onLookChanged(pool.navigatorName(rosterHost))
        drainMainQueue()

        XCTAssertEqual(pool.state.hiddenHostAt(roster.absoluteString), rosterHost)
    }

    func testANewSessionForgetsTheListWhichTheNextPageGivesAgainForItsOwnSession() throws {
        listingRosterAndLeave()
        pool.onLoaded("page-0", url: roster.absoluteString)
        drainMainQueue()

        pool.onSessionChanged(from: PagePool.mainNavigatorName)
        drainMainQueue()
        XCTAssertNil(pool.state.hiddenHostAt(roster.absoluteString), "the old session's tabs go")
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        assertEventually("a spare to start") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()

        XCTAssertNotNil(pool.state.hiddenHostAt(roster.absoluteString), "roster loads ahead again for the new session")
    }
}
