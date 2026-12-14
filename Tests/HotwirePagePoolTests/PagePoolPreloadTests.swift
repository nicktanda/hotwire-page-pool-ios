import HotwireNative
import WebKit
import XCTest

@testable import HotwirePagePool

final class PagePoolPreloadStateTests: PagePoolStateTestCase {
    func testOfThePagesBackCantReachOneKeptLongerSuchAsATabIsReusedAndDroppedOnlyAfterTheOthers() {
        let pool = pool()
        visit(pool, inbox)
        visit(pool, calendar)
        visit(pool, settings)
        _ = goBack(pool)
        _ = goBack(pool)
        pool.keptLonger = { $0 == 2 }

        XCTAssertEqual(pool.droppable(), [3, 2], "calendar was seen longer ago, but is kept longer")
        XCTAssertEqual(
            pool.navigate(to: "\(overview)/x", canGrow: false), .load(hostId: 3, url: "\(overview)/x", create: false),
            "settings goes first, calendar is kept longer, and main is where back goes"
        )
    }

    func testAPageBackCanReachIsKeptOverOneItCantAndThoseBackCanReachGoOldestFirstTabOrNot() {
        let pool = pool()
        visit(pool, inbox)
        visit(pool, calendar)
        visit(pool, settings)
        pool.keptLonger = { $0 == self.main }

        XCTAssertEqual(pool.droppable(), [1, 2], "back reaches both, and inbox was seen longest ago")
        XCTAssertEqual(
            pool.navigate(to: "\(overview)/x", canGrow: false), .load(hostId: main, url: "\(overview)/x", create: false),
            "main is a tab, but back would reach it last"
        )
    }

    func testATabLoadedWhileQuietAndRedirectedToTodayAsACalendarTabIsStillCountsAsAPageBackCanReach() throws {
        let pool = pool(capacity: 5)
        let tab = "https://app.example.com/app/schedules/team"
        _ = pool.warmSpare(spare)
        let tabHost = try XCTUnwrap(pool.preload(tab))
        // It lands out of sight, so the back stack never hears where it ended up.
        pool.onPageChanged(tabHost, url: "\(tab)/2026-10-27?location=1")
        XCTAssertEqual(pool.navigate(to: tab, canGrow: true), .show(hostId: tabHost))
        pool.onShown(tabHost, at: tick())
        visit(pool, inbox)
        visit(pool, settings)
        pool.keptLonger = { $0 == self.main }

        XCTAssertEqual(
            pool.navigate(to: "\(overview)/x", canGrow: false), .load(hostId: main, url: "\(overview)/x", create: false),
            "the calendar is where back goes next but one, so main, which back reaches last, makes way"
        )
    }

    func testATabBackCantReachMakesWayBeforeAPageItCan() {
        let pool = pool()
        visit(pool, inbox)
        visit(pool, calendar)
        _ = goBack(pool)
        visit(pool, settings)
        pool.keptLonger = { $0 == 2 }

        XCTAssertEqual(pool.droppable().first, 2, "calendar is a tab, but back no longer reaches it; inbox it does")
    }

    let spare = "https://app.example.com/app/page_pool/spare"

    func testAListedPageLoadsWithinTheSpareOnceItHasStartedAndGoingThereShowsIt() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        XCTAssertEqual(pool.preload(calendar), 1)
        XCTAssertNil(pool.warmHostId, "the next spare starts afresh")
        XCTAssertEqual(pool.navigate(to: calendar, canGrow: true), .show(hostId: 1))
    }

    func testASpareStillStartingIsntGivenToAListedPage() {
        let pool = pool()
        _ = pool.warmSpare(spare)
        pool.isStarted = { _ in false }

        XCTAssertNil(pool.preload(calendar))
        XCTAssertEqual(pool.warmHostId, 1)
    }

    func testAListedPageThatSendsItselfOnToTodayInASecondVisitOutOfSightIsStillFoundByItsTab() throws {
        let pool = pool()
        let hours = "https://app.example.com/app/hours/me"
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(hours))

        pool.onPageChanged(tab, url: spare)
        pool.onPageChanged(tab, url: hours)
        pool.onPageChanged(tab, url: "\(hours)/2026-10-28")

        XCTAssertEqual(pool.navigate(to: hours, canGrow: true), .show(hostId: tab))
    }

    func testAListedPageSentElsewhereOutOfSightAfterItLandedNoLongerAnswersToItsTab() throws {
        let pool = pool()
        let calendar = "https://app.example.com/app/schedules/me"
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(calendar))
        pool.onPageChanged(tab, url: "\(calendar)/2026-10-28")

        pool.onPageChanged(tab, url: "https://app.example.com/app/inbox")

        XCTAssertNotEqual(pool.navigate(to: calendar, canGrow: true), .show(hostId: tab))
    }

    func testNothingIsPreloadedBeforeTheSpareWhichEveryOtherNewPageNeeds() {
        let pool = pool()

        XCTAssertNil(pool.preload(calendar))
    }

    func testPagesArePreloadedOnlyWhileThereIsRoomForThemAndTheSpare() {
        let pool = pool(capacity: 3)
        _ = pool.warmSpare(spare)
        XCTAssertEqual(pool.preload(calendar), 1)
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
        let tab = try XCTUnwrap(pool.preload(calendar))
        var loadAgain: [String] = []
        pool.onUnseenReused = { loadAgain.append($0) }

        XCTAssertEqual(pool.navigate(to: inbox, canGrow: true), .load(hostId: tab, url: inbox, create: false))
        XCTAssertEqual(loadAgain, [calendar])
    }

    func testATabTakenOverWhileLoadingAheadHasItsLateReportsCheckedButShowsNoOtherPageSoItCanComeForwardOnTime() throws {
        let pool = pool()
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(calendar))

        pool.takeOverLoadAhead(tab, url: calendar)

        XCTAssertTrue(pool.loadReusesHost, "the spare's own late report isn't taken for the tab")
        XCTAssertFalse(pool.loadShowsAnotherPage)
    }

    func testBackToATabStillLoadingAheadTakesOverItsLoadAndCancellingItPutsThePageOnScreenBackOnTop() throws {
        let pool = pool()
        visit(pool, calendar)
        visit(pool, settings)
        let onScreen = pool.currentHostId
        pool.drop(1)
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(calendar))
        XCTAssertEqual(pool.backTo, calendar, "precondition: back goes to calendar")

        pool.takeOverLoadAhead(tab, url: calendar, goingBack: true)

        XCTAssertEqual(pool.currentHostId, onScreen)
        XCTAssertEqual(pool.loadingHostId, tab)
        XCTAssertEqual(pool.stackEntries.map { $0.url.components(separatedBy: "?")[0] }, [overview, calendar])
        XCTAssertEqual(pool.stackEntries.last?.hostId, tab)
        XCTAssertNil(pool.backTo, "back now cancels the load")
        pool.cancelPending()
        XCTAssertEqual(pool.stackEntries.map { $0.url.components(separatedBy: "?")[0] }, [overview, calendar, settings])
    }

    func testALateReportFromTheSparesPageIsIgnoredOnceATapReusesTheTabLoadingAheadInItEvenAfterTheTapsVisitStarted() throws {
        let pool = pool()
        _ = pool.warmSpare(spare)
        let tab = try XCTUnwrap(pool.preload(calendar))
        XCTAssertEqual(pool.navigate(to: inbox, canGrow: false), .load(hostId: tab, url: inbox, create: false), "precondition: inbox reuses the tab")
        let token = try XCTUnwrap(pool.loadToken)
        pool.onLoadStarted(hostId: tab, token: token)

        pool.onPageChanged(tab, url: spare)

        XCTAssertTrue(pool.isSpareReport(tab, url: spare))
        XCTAssertEqual(pool.stackEntries.last?.url, inbox)
        XCTAssertEqual(pool.urlOf(tab), inbox)
    }

    func testATabLoadedAheadRemembersTheListedPageEvenWhenTheSiteSendsItElsewhere() {
        let pool = pool()
        _ = pool.warmSpare(spare)
        _ = pool.preload(calendar)
        let login = "https://app.example.com/login"

        pool.onPageChanged(1, url: login)
        pool.onPageChanged(1, url: "\(login)/sso")

        XCTAssertNil(pool.pageIn(1)?.openedFor, "precondition: it no longer answers to calendar")
        XCTAssertEqual(pool.pageIn(1)?.loadedAheadFor, calendar, "so a failure still counts against calendar")
    }

    func testNoPageCountsAsUnderTheSitesRootButTheRootItself() {
        XCTAssertTrue(isUnder("https://app.example.com/", "https://app.example.com"))
        XCTAssertFalse(isUnder("https://app.example.com/app/inbox", "https://app.example.com/"))
    }

    func testAPreloadedPageIsUnseenUntilItIsFirstShown() {
        let pool = pool()
        _ = pool.warmSpare(spare)
        _ = pool.preload(calendar)

        XCTAssertTrue(pool.isUnseen(1))
        visit(pool, calendar)
        XCTAssertFalse(pool.isUnseen(1))
        XCTAssertFalse(pool.isUnseen(main))
    }

    func testAPreloadedPageTheUserNeverSawIsTheFirstToGoWhenMemoryRunsLow() {
        let pool = pool()
        visit(pool, inbox)
        visit(pool, overview)
        _ = pool.warmSpare(spare)

        XCTAssertEqual(pool.preload(calendar), 2)
        XCTAssertEqual(pool.droppable(), [2, 1])
    }

}

final class PagePreloadsTests: SiteTestCase {
    private let overview = "https://app.example.com/app/overview"
    private let calendar = "https://app.example.com/app/schedules/me"

    func testTheNextPageToLoadIsTheFirstListedThatIsntLiveAlready() {
        let preloads = PagePreloads()
        preloads.set([overview, calendar])

        XCTAssertEqual(preloads.next { $0 == self.overview }, calendar)
    }

    func testEachPageIsLoadedOnceASessionEvenOnceItHasGoneAgain() {
        let preloads = PagePreloads()
        preloads.set([calendar])

        preloads.loading(calendar)

        XCTAssertNil(preloads.next { _ in false })
    }

    func testANewListReplacesTheOldOne() {
        let preloads = PagePreloads()
        preloads.set([calendar])

        preloads.set([overview])

        XCTAssertEqual(preloads.next { _ in false }, overview)
    }

    func testANewSessionStartsWithNoListAndEveryPageWorthLoadingAgain() {
        let preloads = PagePreloads()
        preloads.set([calendar])
        preloads.loading(calendar)

        preloads.forgetSession()

        XCTAssertNil(preloads.next { _ in false })
        preloads.set([calendar])
        XCTAssertEqual(preloads.next { _ in false }, calendar)
    }

    func testAPageThatFailedLoadsAgainOnlyOnceThePersonMovesOnAndAtMostThreeTimesASession() {
        let preloads = PagePreloads()
        preloads.set([calendar])
        for tried in 1..<PagePoolRules.preloadTries {
            preloads.loading(calendar)
            preloads.failed(calendar)
            XCTAssertNil(preloads.next { _ in false }, "try \(tried) failed: not again until the person moves on")
            preloads.tryFailedAgain()
            XCTAssertEqual(preloads.next { _ in false }, calendar, "try \(tried) failed: again once they have")
        }

        preloads.loading(calendar)
        preloads.failed(calendar)
        preloads.tryFailedAgain()

        XCTAssertNil(preloads.next { _ in false }, "no more that session")
    }

    func testMovingOnDoesntLoadAgainAPageThatLoadedFine() {
        let preloads = PagePreloads()
        preloads.set([calendar])
        preloads.loading(calendar)

        preloads.tryFailedAgain()

        XCTAssertNil(preloads.next { _ in false })
    }

    func testANewSessionGivesAPageThatFailedItsThreeTriesAgain() {
        let preloads = PagePreloads()
        preloads.set([calendar])
        for _ in 0..<PagePoolRules.preloadTries {
            preloads.loading(calendar)
            preloads.failed(calendar)
            preloads.tryFailedAgain()
        }

        preloads.forgetSession()
        preloads.set([calendar])
        preloads.loading(calendar)
        preloads.failed(calendar)
        preloads.tryFailedAgain()

        XCTAssertEqual(preloads.next { _ in false }, calendar)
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
        listingCalendarAndInbox(ahead: false)

        XCTAssertFalse(pool.state.livePages.contains { $0.url == calendar.absoluteString })
        XCTAssertTrue(recorded.contains { $0.hasPrefix("page loaded ahead couldn't be visited") }, "\(recorded)")
        assertEventually("a new spare to start in its place") { self.pool.state.warmHostId != nil }
        XCTAssertEqual(pool.outOfSight.starting, pool.state.warmHostId, "nothing waits on the page that was let go")
    }

    func testOnAnotherOriginTheSpareStartsOnTheAppsOwnOriginAndNothingListedIsLoaded() {
        let otherOverview = URL(string: "https://other.example.com/app/overview")!
        pool.onPageLanded(PagePool.mainNavigatorName, otherOverview)
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me /app/inbox")
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }

        XCTAssertEqual(pool.navigator(for: 1).flatMap(screenURL(of:)), spare)

        spy(1)?.shownURL = spare
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()

        XCTAssertNil(pool.state.hiddenHostAt("https://other.example.com/app/schedules/me"))
        XCTAssertNil(pool.state.hiddenHostAt(calendar.absoluteString))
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
        XCTAssertNil(pool.state.hiddenHostAt(calendar.absoluteString), "nothing tried to load it on the wrong site")
        assertEventually("a new spare to start") { self.pool.state.warmHostId != nil }
        let newSpare = try XCTUnwrap(pool.state.warmHostId)
        XCTAssertEqual(pool.navigator(for: newSpare).flatMap(screenURL(of:)), spare, "the new spare is on the app's origin")
    }

    func testASpareThatFailedIsTriedAgainOnceAnotherPageComesForward() throws {
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)
        drainMainQueue()
        let warm = try XCTUnwrap(pool.state.warmHostId, "a new spare started")
        pool.onLoadFailed(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()
        XCTAssertNil(pool.state.warmHostId, "precondition: the spare went")

        pool.navigate(calendar)
        XCTAssertEqual(pool.state.currentHostId, 1, "precondition: calendar came forward")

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
            assertEventually("try \(tried): calendar to load ahead") { self.pool.state.hiddenHostAt(self.calendar.absoluteString) != nil }
            let loading = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString))
            pool.onLoadFailed(pool.navigatorName(loading), url: calendar.absoluteString)
            drainMainQueue()
            pool.navigate(overview)
            pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
            drainMainQueue()
        }

        assertEventually("a spare to start") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()

        XCTAssertNil(pool.state.hiddenHostAt(calendar.absoluteString), "not after \(PagePoolRules.preloadTries) failures")
    }

    /// The site has the pool on, calendar and inbox are listed, and the spare has landed, so calendar is loading within it.
    /// `ahead` is false for a spare whose visit ahead can't start.
    private func listingCalendarAndInbox(ahead: Bool = true) {
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me /app/inbox")
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        pool.onLoaded("page-0", url: spare.absoluteString)
        guard ahead else { return drainMainQueue() }
        assertEventually("calendar to load ahead in the spare") { self.pool.state.hiddenHostAt(self.calendar.absoluteString) != nil }
    }

    func testAListSplitAcrossLinesAsAMultiLineAttributeWritesItStillLoadsItsPages() {
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "\n  /app/schedules/me\n\t/app/inbox\n")
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()

        XCTAssertEqual(pool.state.hiddenHostAt(calendar.absoluteString), 1)
    }

    func testATabLoadedWhileQuietWhichBackCantReachMakesWayBeforeThePagesBackCanReach() {
        let profile = URL(string: "https://app.example.com/app/profile")!
        let settings = URL(string: "https://app.example.com/app/settings")!
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-0", url: calendar.absoluteString)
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

        let tab = pool.state.hiddenHostAt(calendar.absoluteString)

        pool.navigate(URL(string: "https://app.example.com/app/hours")!)

        XCTAssertEqual(pool.state.loadingHostId, tab, "the tab makes way, though it is kept longer, since back can't reach it")
        XCTAssertNotNil(pool.state.hiddenHostAt(profile.absoluteString), "profile is kept, since back goes there")
    }

    func testOnceTheSpareHasLandedTheFirstListedPageLoadsWithinItOutOfSightMarkedAsLoadedAhead() {
        listingCalendarAndInbox()

        XCTAssertTrue(recorded.contains("page preloaded page=page-0 url=\(calendar.absoluteString)"), "\(recorded)")
        let visit = spy(1)?.evaluated.last { $0.contains("visitLocationWithOptionsAndRestorationIdentifier") } ?? ""
        XCTAssertTrue(visit.contains("__pagePoolLoadingAhead = true"), visit)
        XCTAssertTrue(containers.starting === pool.navigator(for: 1)?.rootViewController, "in the window until it lands")
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertFalse(pool.state.canGoBack)
    }

    func testTheListedPagesLoadOneAtATimeEachOnceTheOneBeforeHasLandedThroughANewSpare() {
        listingCalendarAndInbox()
        drainMainQueue()
        XCTAssertNil(pool.navigator(for: 2), "calendar hasn't landed yet")

        pool.onLoaded("page-0", url: calendar.absoluteString)
        assertEventually("a new spare to start") { self.pool.state.warmHostId == 2 }

        pool.onLoaded("page-1", url: spare.absoluteString)
        assertEventually("inbox to load ahead in the new spare") {
            self.recorded.contains("page preloaded page=page-1 url=\(self.inbox.absoluteString)")
        }
    }

    func testAPreloadedPageLeavesTheWindowOnceItHasLanded() {
        listingCalendarAndInbox()
        pool.state.capacity = 2

        pool.onLoaded("page-0", url: calendar.absoluteString)

        XCTAssertNil(containers.starting)
    }

    func testATabGivenUpOnWhileLoadingAheadGoesSoATapDoesntShowItHalfLoaded() {
        pool.outOfSight.giveUpAfter = 0.05
        listingCalendarAndInbox()

        assertEventually("calendar to be given up on") { self.pool.state.hiddenHostAt(self.calendar.absoluteString) == nil }
        XCTAssertTrue(recorded.contains("gave up on a page starting out of sight page=page-0"), "\(recorded)")

        pool.navigate(calendar)

        XCTAssertFalse(recorded.contains { $0.hasPrefix("kept page shown") }, "\(recorded)")
    }

    func testTheSparesOwnPageReportingLateIsntTheTabLoadedInItLanding() {
        listingCalendarAndInbox()
        XCTAssertEqual(pool.outOfSight.starting, 1, "precondition: calendar is loading ahead in the spare")

        pool.onLoaded("page-0", url: spare.absoluteString)

        XCTAssertEqual(pool.outOfSight.starting, 1)
        XCTAssertTrue(containers.starting === pool.navigator(for: 1)?.rootViewController, "still in the window")
    }

    func testTheSparesOwnPageReportingLateIsntTakenForTheTabLoadingAfreshInItAfterAFormWasSent() {
        listingCalendarAndInbox()
        pool.onDataChanged(PagePool.mainNavigatorName)
        pool.navigate(calendar)
        drainMainQueue()

        pool.onLoaded("page-0", url: spare.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen, as calendar hasn't landed")
        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertEqual(pool.state.stackEntries.last?.url, calendar.absoluteString)
    }

    func testTheSparesOwnPageReportingLateIsntTakenForAnotherPageATapLoadsInTheTabsWebView() {
        listingCalendarAndInbox()
        pool.navigate(inbox)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: inbox loads in the web view calendar had started")
        drainMainQueue()

        pool.onLoaded("page-0", url: spare.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen, as inbox hasn't landed")
        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertEqual(pool.state.stackEntries.last?.url, inbox.absoluteString)
    }

    func testBackToATabStillLoadingAheadLoadsItBehindWithTheSpinnerAndOnlyTellsItItsShownOnceItLands() throws {
        switchOn()
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        // Calendar is seen, then Home again, and then memory takes calendar back.
        pool.navigate(calendar)
        let seen = try XCTUnwrap(pool.state.loadingHostId)
        pool.onLoaded(pool.navigatorName(seen), url: calendar.absoluteString)
        drainMainQueue()
        pool.navigate(overview)
        pool.pages.drop(seen)
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        let warm = try XCTUnwrap(pool.state.warmHostId, "precondition: a spare has started")
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString), "precondition: calendar is loading ahead")

        XCTAssertTrue(pool.back())

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen while calendar lands")
        XCTAssertEqual(pool.state.loadingHostId, tab)
        XCTAssertTrue(host.isShowingLoading)
        XCTAssertFalse(spy(tab)?.evaluated.contains { $0.contains("__pagePoolShown") } ?? true, "not told it's shown before it has landed")

        pool.onLoaded(pool.navigatorName(tab), url: calendar.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, tab)
        XCTAssertTrue(spy(tab)?.evaluated.contains(PageScripts.shown(firstShow: true)) ?? false, "the site is told it's shown, for what it held back")
        XCTAssertEqual(pool.state.stackEntries.map(\.url), [overview.absoluteString, calendar.absoluteString])
    }

    func testGoingToAPreloadedPageShowsItStraightAway() {
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)

        pool.navigate(calendar)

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
        pool.navigate(inbox)
        XCTAssertEqual(pool.state.loadingHostId, spareHost, "precondition: inbox loads behind, within the spare")
        // Sent as it loads, before it comes forward, so it isn't taken.
        deliver(["action": "preload", "paths": "/app/schedules/me"], from: name)

        pool.onLoaded(name, url: inbox.absoluteString)
        assertEventually("inbox to come forward") { self.pool.state.currentHostId == spareHost }
        XCTAssertEqual(spy(spareHost)?.evaluated.filter { $0.contains("__pagePoolShown") }, [PageScripts.shown(firstShow: false)])
        deliver(["action": "preload", "paths": "/app/schedules/me"], from: name)
        assertEventually("a new spare to start") { self.pool.state.warmHostId != nil }
        let next = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(next), url: spare.absoluteString)

        assertEventually("calendar to load ahead") { self.pool.state.hiddenHostAt(self.calendar.absoluteString) != nil }
    }

    func testATabTappedWhileStillLoadingAheadLoadsBehindWithTheSpinnerAndComesForwardOnceItLands() {
        listingCalendarAndInbox()

        pool.navigate(calendar)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen while calendar lands")
        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertTrue(host.isShowingLoading)

        pool.onLoaded("page-0", url: calendar.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertTrue(
            spy(1)?.evaluated.contains("window.__pagePoolShown && window.__pagePoolShown(true)") ?? false,
            "told it's shown for the first time, so it fetches what the site held back while it loaded ahead"
        )
    }

    func testATabTappedWhileStillLoadingAheadThenLeftForAnotherTapGivesThatTapItsWebView() {
        listingCalendarAndInbox()
        pool.navigate(calendar)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: calendar loads behind")

        pool.navigate(inbox)

        XCTAssertEqual(pool.state.loadingHostId, 1, "inbox loads in the web view calendar had started")
        XCTAssertEqual(pool.state.loadingURL, inbox.absoluteString)
    }

    func testATabTappedWhileLoadingAheadJustAfterAFormWasSentLoadsAfreshBehindHomeInTheSameWebView() {
        listingCalendarAndInbox()
        pool.onDataChanged(PagePool.mainNavigatorName)

        pool.navigate(calendar)
        drainMainQueue()

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen")
        XCTAssertEqual(pool.state.loadingHostId, 1, "calendar loads behind, in the web view it was loading ahead in")
        let visit = spy(1)?.evaluated.last { $0.contains("visitLocationWithOptionsAndRestorationIdentifier") } ?? ""
        XCTAssertTrue(visit.contains("__pagePoolLoadingAhead = false"), "no longer marked as loaded ahead: \(visit)")
    }

    func testATabTakenOverWhileStillLoadingComesForwardOnceTheLoadTimeoutPassesAndIsToldItsShownOnceItLands() {
        pool.loadTimeout = 0.05
        listingCalendarAndInbox()
        pool.navigate(calendar)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: calendar loads behind")

        assertEventually("calendar to come forward once its timeout runs out") { self.pool.state.currentHostId == 1 }
        XCTAssertFalse(spy(1)?.evaluated.contains { $0.contains("__pagePoolShown") } ?? true, "not while its web view still holds the spare")

        pool.onLoaded("page-0", url: calendar.absoluteString)

        XCTAssertTrue(spy(1)?.evaluated.contains(PageScripts.shown(firstShow: true)) ?? false, "the site is told it's shown, for what it held back")
    }

    func testATabTakenOverThatCameForwardIsStillToldItsShownAfterAnotherLoadIsGivenUpOn() {
        pool.loadTimeout = 0.05
        listingCalendarAndInbox()
        pool.navigate(calendar)
        assertEventually("calendar to come forward once its timeout runs out") { self.pool.state.currentHostId == 1 }

        pool.navigate(inbox)
        XCTAssertNotNil(pool.state.loadingHostId, "precondition: inbox loads behind calendar")
        pool.cancelLoad()
        pool.onLoaded("page-0", url: calendar.absoluteString)

        XCTAssertTrue(spy(1)?.evaluated.contains(PageScripts.shown(firstShow: true)) ?? false)
    }

    func testALateFailureOfTheSparesOwnPageDoesntDropTheTabNowLoadingInIt() {
        listingCalendarAndInbox()
        XCTAssertEqual(pool.state.hiddenHostAt(calendar.absoluteString), 1, "precondition: calendar is loading ahead in the spare")

        pool.onLoadFailed("page-0", url: spare.absoluteString)

        XCTAssertEqual(pool.state.hiddenHostAt(calendar.absoluteString), 1)
    }

    func testATabLoadingAheadWhoseWebViewATapTakesLoadsAheadAgainOnceThereIsASpare() throws {
        listingCalendarAndInbox()
        pool.navigate(inbox)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: inbox loads in the web view calendar had started")
        pool.onLoaded("page-0", url: inbox.absoluteString)
        drainMainQueue()

        let warm = try XCTUnwrap(pool.state.warmHostId, "a new spare starts")
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()

        XCTAssertNotNil(pool.state.hiddenHostAt(calendar.absoluteString), "calendar is loading ahead again \(recorded)")
    }

    func testALateRefusalOfAVisitAheadLeavesTheTapThatTookItsWebViewAlone() throws {
        // Turbo isn't ready, and the page answers a moment later.
        Hotwire.config.makeCustomWebView = { configuration in
            let webView = SpyWebView(frame: .zero, configuration: configuration)
            webView.holdsAnswers = true
            return webView
        }
        listingCalendarAndInbox()
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString))
        pool.navigate(inbox)
        XCTAssertEqual(pool.state.loadingHostId, tab, "precondition: inbox reuses the web view calendar was loading ahead in")

        try XCTUnwrap(spy(tab)).answerHeldScripts()

        XCTAssertFalse(recorded.contains { $0.hasPrefix("tapped page loaded in full") }, "\(recorded)")
        XCTAssertEqual(pool.state.loadingURL, inbox.absoluteString)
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
        pool.navigate(calendar)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: calendar was taken over while its visit was asked for")

        tab.answerHeldScripts()

        XCTAssertEqual(pool.navigator(for: 1).flatMap(screenURL(of:)), calendar, "Hotwire loads it in full")
        XCTAssertEqual(pool.state.loadingHostId, 1, "behind the spinner, as any tapped page")
        XCTAssertTrue(host.isShowingLoading)
    }

    func testATabTappedWhileStillLoadingAheadThenLeftWithBackGoesAndLoadsAheadAgain() throws {
        listingCalendarAndInbox()
        pool.navigate(calendar)

        XCTAssertTrue(pool.back())
        drainMainQueue()

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertFalse(pool.state.livePages.contains { $0.hostId == 1 }, "the tab nobody saw goes")
        let warm = try XCTUnwrap(pool.state.warmHostId, "a new spare starts in its place")
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()
        XCTAssertTrue(pool.state.livePages.contains { $0.url == calendar.absoluteString }, "calendar is loading ahead again \(recorded)")
    }

    func testTurboAskingATabLoadedAheadToReloadFromScratchLetsItGo() {
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)

        pool.onPageInvalidated("page-0", url: calendar.absoluteString)

        XCTAssertFalse(pool.state.livePages.contains { $0.url == calendar.absoluteString })
    }

    func testATabThatFailsToLoadAheadLoadsAgainOnlyOnceThePersonMovesOn() throws {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        drainMainQueue()
        pool.onLoaded("page-0", url: spare.absoluteString)
        drainMainQueue()
        XCTAssertTrue(pool.state.livePages.contains { $0.url == calendar.absoluteString }, "precondition: calendar is loading ahead")

        pool.onLoadFailed("page-0", url: calendar.absoluteString)
        drainMainQueue()
        XCTAssertFalse(pool.state.livePages.contains { $0.url == calendar.absoluteString })
        let warm = try XCTUnwrap(pool.state.warmHostId, "a new spare starts in its place")
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        clock += 60 * 60
        pool.outOfSight.whenQuiet()
        drainMainQueue()
        XCTAssertFalse(pool.state.livePages.contains { $0.url == calendar.absoluteString }, "not again, however long it has been")
        XCTAssertNil(pool.outOfSight.lookAgainAt, "nothing is timed to try again")
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        drainMainQueue()
        XCTAssertFalse(pool.state.livePages.contains { $0.url == calendar.absoluteString }, "nor once the page on screen loads again, as a live update makes it")

        pool.navigate(overview)
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)

        assertEventually("calendar to load ahead again") { self.pool.state.livePages.contains { $0.url == self.calendar.absoluteString } }
    }

    func testTurboAskingThePageLoadingBehindToReloadFromScratchKeepsItLoadingAtThePageThePoolSentItTo() {
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)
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
            paths: "/admin/dashboard //evil.example.com/app/inbox https://evil.example.com/app/inbox"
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
        XCTAssertNil(pool.state.hiddenHostAt(calendar.absoluteString))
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
        listingCalendarAndInbox()

        pool.onLoadFailed("page-0", url: calendar.absoluteString)

        XCTAssertFalse(pool.state.livePages.contains { $0.url == calendar.absoluteString })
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
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString))
        let webView = try XCTUnwrap(spy(tab))
        let hotwire = HotwireNavigation()
        webView.navigationDelegate = hotwire

        try XCTUnwrap(webView.relay).webViewWebContentProcessDidTerminate(webView)

        XCTAssertEqual(hotwire.processEnded, 0, "Hotwire isn't asked to load it again")
        assertEventually("the tab to go") { self.pool.state.hiddenHostAt(self.calendar.absoluteString) == nil }
    }

    func testATabLoadedAheadWhoseWebViewHotwireRebuiltGoes() throws {
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString))

        pool.noteSessionWebView(SpyWebView(frame: .zero, configuration: WKWebViewConfiguration()), of: tab)

        assertEventually("the tab to go") { self.pool.state.hiddenHostAt(self.calendar.absoluteString) == nil }
    }

    func testATabWhoseWebViewEndedThenTakenForAnotherPageIsLeftToThatPage() throws {
        listingCalendarAndInbox()
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString))
        let webView = try XCTUnwrap(spy(tab))
        webView.navigationDelegate = HotwireNavigation()

        try XCTUnwrap(webView.relay).webViewWebContentProcessDidTerminate(webView)
        pool.navigate(inbox)
        XCTAssertEqual(pool.state.loadingHostId, tab, "precondition: inbox reuses the web view calendar was loading ahead in")
        drainMainQueue()
        let before = webView.evaluated.count
        pool.onLoaded(pool.navigatorName(tab), url: spare.absoluteString)

        XCTAssertFalse(webView.evaluated.dropFirst(before).contains { $0.isVisit(to: "inbox") }, "inbox's own visit loads it, not a reload as well")
    }

    func testATabTappedJustAsItsWebViewEndsIsLoadedAgainAndSentToThePageTapped() throws {
        listingCalendarAndInbox()
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString))
        let webView = try XCTUnwrap(spy(tab))
        let hotwire = HotwireNavigation()
        webView.navigationDelegate = hotwire

        try XCTUnwrap(webView.relay).webViewWebContentProcessDidTerminate(webView)
        pool.navigate(calendar)
        drainMainQueue()
        XCTAssertEqual(pool.state.loadingHostId, tab, "the tap took the tab over, so it stays")
        let before = webView.evaluated.count
        pool.onLoaded(pool.navigatorName(tab), url: spare.absoluteString)

        XCTAssertTrue(webView.evaluated.dropFirst(before).contains { $0.isVisit(to: "schedules/me") }, "sent back to calendar once loaded again")
    }

    func testATabWhoseWebViewEndedIsntLoadedAheadAgainThatSession() throws {
        pool.outOfSight.memoryRest = 0.05
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)
        let tab = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString))
        let webView = try XCTUnwrap(spy(tab))
        webView.navigationDelegate = HotwireNavigation()
        try XCTUnwrap(webView.relay).webViewWebContentProcessDidTerminate(webView)
        assertEventually("the tab to go") { self.pool.state.hiddenHostAt(self.calendar.absoluteString) == nil }

        pool.navigate(overview)
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        assertEventually("a spare to start once memory has rested") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()

        XCTAssertNil(pool.state.hiddenHostAt(calendar.absoluteString), "memory took it back, so it isn't loaded again")
        XCTAssertNotNil(pool.state.hiddenHostAt(inbox.absoluteString), "the next listed page loads instead")
    }

    func testAPageMemoryTookBackIsNotLoadedAgainThatSession() throws {
        pool.outOfSight.memoryRest = 0.05
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-1", url: spare.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-1", url: inbox.absoluteString)

        pool.onMemoryWarning()
        assertEventually("a spare to start once memory has rested") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()

        XCTAssertTrue(pool.state.warmHostId == warm, "the spare stays a spare")
        XCTAssertFalse(pool.state.livePages.contains { $0.url == calendar.absoluteString || $0.url == inbox.absoluteString })
    }

    func testAChangeInHowEveryPageLooksLetsTheHiddenTabsGoAndTheyLoadAheadAgain() throws {
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-1", url: spare.absoluteString)
        drainMainQueue()
        pool.onLoaded("page-1", url: inbox.absoluteString)
        drainMainQueue()
        XCTAssertNotNil(pool.state.hiddenHostAt(calendar.absoluteString), "precondition: calendar was loaded ahead")

        pool.onLookChanged(PagePool.mainNavigatorName)
        XCTAssertFalse(pool.state.livePages.contains { $0.url == calendar.absoluteString || $0.url == inbox.absoluteString }, "the old look's pages have gone")
        assertEventually("a new spare to start") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)

        assertEventually("calendar to load ahead again") { self.pool.state.hiddenHostAt(self.calendar.absoluteString) != nil }
    }

    func testOnlyThePageOnScreenCanSayEveryPagesLookChanged() throws {
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)
        drainMainQueue()
        let calendarHost = try XCTUnwrap(pool.state.hiddenHostAt(calendar.absoluteString), "precondition: calendar was loaded ahead")

        pool.onLookChanged(pool.navigatorName(calendarHost))
        drainMainQueue()

        XCTAssertEqual(pool.state.hiddenHostAt(calendar.absoluteString), calendarHost)
    }

    func testANewSessionForgetsTheListWhichTheNextPageGivesAgainForItsOwnSession() throws {
        listingCalendarAndInbox()
        pool.onLoaded("page-0", url: calendar.absoluteString)
        drainMainQueue()

        pool.onSessionChanged(from: PagePool.mainNavigatorName)
        drainMainQueue()
        XCTAssertNil(pool.state.hiddenHostAt(calendar.absoluteString), "the old session's tabs go")
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/schedules/me")
        assertEventually("a spare to start") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        drainMainQueue()

        XCTAssertNotNil(pool.state.hiddenHostAt(calendar.absoluteString), "calendar loads ahead again for the new session")
    }
}
