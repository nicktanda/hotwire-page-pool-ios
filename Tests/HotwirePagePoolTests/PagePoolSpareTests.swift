import WebKit
import XCTest

@testable import HotwirePagePool

final class PagePoolSpareStateTests: PagePoolStateTestCase {
    let spare = "https://app.example.com/app/page_pool/spare"

    func testAFreeNavigatorIsReadiedAsTheSpareWhileThereIsRoomForAnotherPage() {
        let pool = pool()

        XCTAssertEqual(pool.warmSpare(spare), 1)
        XCTAssertEqual(pool.warmHostId, 1)
    }

    func testALoadIntoTheSpareStillHasItsLateReportsCheckedButShowsNoOtherPageSoItCanComeForwardEarly() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        XCTAssertEqual(pool.navigate(to: inbox, canGrow: true), .load(hostId: 1, url: inbox, create: false, warm: true))
        XCTAssertTrue(pool.loadReusesHost, "the spare's own late report isn't taken for the new page")
        XCTAssertFalse(pool.loadShowsAnotherPage)
    }

    func testOnlyOneSpareIsReadiedAtATime() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        XCTAssertNil(pool.warmSpare(spare))
    }

    func testNoSpareIsReadiedWithoutRoomForAnotherPage() {
        let pool = pool(capacity: 2)
        visit(pool, inbox)

        XCTAssertNil(pool.warmSpare(spare))
    }

    private func growingThroughSpare(capacity: Int = 4) -> PagePoolState {
        let pool = pool(capacity: capacity)
        pool.growsThroughSpare = true
        return pool
    }

    func testASpareStillStartingIsPassedOverForAPageThatHasStartedWhichIsReused() {
        let pool = growingThroughSpare()
        _ = pool.warmSpare(spare)
        visit(pool, inbox)
        _ = pool.warmSpare(spare)
        pool.isStarted = { _ in false }

        XCTAssertEqual(pool.navigate(to: calendar, canGrow: true), .load(hostId: main, url: calendar, create: false))
        XCTAssertEqual(pool.warmHostId, 2, "the spare keeps starting for the next tap")
    }

    func testWithNoOtherPageStartedATapVisitsWithinThePageOnScreenRatherThanWait() {
        let pool = growingThroughSpare()
        _ = pool.warmSpare(spare)
        pool.isStarted = { _ in false }

        XCTAssertEqual(pool.navigate(to: inbox, canGrow: true), .load(hostId: main, url: inbox, create: false))
    }

    func testAPageOnScreenHoldingTypingStillGetsANewWebViewWhenThereIsNowhereElseToGo() {
        let pool = growingThroughSpare()
        _ = pool.warmSpare(spare)
        pool.isStarted = { _ in false }

        XCTAssertEqual(pool.navigate(to: inbox, canGrow: true, holdsTyping: { $0 == self.main }), .load(hostId: 2, url: inbox, create: true))
    }

    func testASpareStillStartingCountsTowardTheLimitSoAPageHoldingTypingAtTheLimitGivesUpItsWebViewInstead() {
        let pool = growingThroughSpare(capacity: 2)
        _ = pool.warmSpare(spare)
        pool.isStarted = { _ in false }

        XCTAssertEqual(pool.navigate(to: inbox, canGrow: true, holdsTyping: { $0 == self.main }), .load(hostId: main, url: inbox, create: false))
    }

    func testThePageOnScreenGivesUpItsWebViewBeforeAHiddenPageHoldingTypingDoes() {
        let pool = growingThroughSpare()
        _ = pool.warmSpare(spare)
        visit(pool, inbox)

        XCTAssertEqual(pool.navigate(to: calendar, canGrow: true, holdsTyping: { $0 == self.main }), .load(hostId: 1, url: calendar, create: false))
    }


    func testANewPageGoesIntoTheSpareRatherThanANewWebView() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        XCTAssertEqual(pool.navigate(to: inbox, canGrow: true), .load(hostId: 1, url: inbox, create: false, warm: true))
        XCTAssertNil(pool.warmHostId)
    }

    func testTheSpareTakesANewPageEvenWhenMemoryIsShortAsItIsStartedAlready() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        XCTAssertEqual(pool.navigate(to: inbox, canGrow: false), .load(hostId: 1, url: inbox, create: false, warm: true))
    }

    func testThePageAfterTheSpareIsUsedGoesIntoANewWebViewNotTheSpares() {
        let pool = pool()
        _ = pool.warmSpare(spare)
        visit(pool, inbox)

        XCTAssertEqual(visit(pool, calendar), .load(hostId: 2, url: calendar, create: true))
    }

    func testALateReportOfTheSparePageIsNotTheNewPages() {
        let pool = pool()
        _ = pool.warmSpare(spare)
        _ = pool.navigate(to: inbox, canGrow: true)

        XCTAssertTrue(pool.isStaleRender(hostId: 1, url: spare))
        XCTAssertFalse(pool.isStaleRender(hostId: 1, url: inbox))
    }

    func testTheSparesEmptyPageReportingAfterAPageWentIntoItIsNotThatPage() throws {
        let pool = pool()
        _ = pool.warmSpare(spare)
        _ = pool.navigate(to: inbox, canGrow: true)
        pool.onLoadStarted(hostId: 1, token: try XCTUnwrap(pool.loadToken))

        pool.onPageChanged(1, url: spare)

        XCTAssertTrue(pool.isSpareReport(1, url: spare))
        XCTAssertEqual(pool.stackEntries.last?.url, inbox)
        XCTAssertNotEqual(pool.urlOf(1), spare)
    }

    func testTheSpareHoldsNoPageSoNothingFindsItKeepsItOrGoesBackToIt() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        XCTAssertFalse(pool.isLive(1))
        XCTAssertNil(pool.hiddenHostAt(spare))
        XCTAssertEqual(pool.droppable(), [])
        XCTAssertFalse(pool.canGoBack)
    }

    func testLettingTheSpareGoFreesItsNavigatorForANewWebView() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        XCTAssertEqual(pool.dropWarm(), 1)

        XCTAssertEqual(pool.navigate(to: inbox, canGrow: true), .load(hostId: 1, url: inbox, create: true))
    }

    func testTheSpareGoesWithTheSessionAsItWasLoadedUnderThePreviousOne() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        XCTAssertEqual(pool.onSessionChanged(), [1])
        XCTAssertNil(pool.warmHostId)
    }

    func testSigningInLeavesNoSpare() {
        let pool = pool()
        _ = pool.warmSpare(spare)

        pool.reset()

        XCTAssertNil(pool.warmHostId)
    }
}

final class PagePoolSpareTests: PagePoolTestCase {
    override var keepsSpare: Bool { true }

    /// Waits for the spare rather than a fixed time, since a busy machine can
    /// take longer, which left tests tapping with no spare.
    private func withSpare() {
        switchOn()
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
    }

    func testTheSpareWaitsUntilThePageOnScreenHasFinishedLoading() {
        pool.options.waitsForSettledPage = true
        switchOn()
        drainMainQueue()
        XCTAssertNil(pool.state.warmHostId, "Home is still loading its frames")

        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)

        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
    }

    func testTheSpareStartsAnywayOnceThePageOnScreenHasBeenWaitedOnLongEnough() {
        pool.options.waitsForSettledPage = true
        pool.outOfSight.settleWaitLimit = 0.1
        switchOn()

        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        XCTAssertTrue(recorded.contains { $0.hasPrefix("page on screen never said it finished loading") }, "\(recorded)")
    }

    func testThePageOnScreenLoadedAgainNativelyStartsNoSpareUntilItHasFinishedAgain() {
        pool.options.waitsForSettledPage = true
        switchOn()
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        pool.onErrorShown(PagePool.mainNavigatorName)

        pool.visitInPlace(PagePool.mainHostId, overview.absoluteString)
        drainMainQueue()
        XCTAssertNil(pool.state.warmHostId, "Home is loading again")

        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
    }

    func testANewDocumentInThePageOnScreenStartsNoSpareUntilItHasFinished() {
        pool.options.waitsForSettledPage = true
        switchOn()
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)

        pool.onDocumentStarted(PagePool.mainNavigatorName)
        drainMainQueue()

        XCTAssertNil(pool.state.warmHostId)
    }

    func testOnceTheSiteHasThePoolOnASpareWebViewStartsOnTheSparePageBehindThePageOnScreen() {
        withSpare()

        XCTAssertEqual(pool.state.warmHostId, 1)
        XCTAssertTrue(recorded.contains("spare started page=page-0"), "\(recorded)")
        XCTAssertTrue(containers.current === pool.main.rootViewController)
        XCTAssertTrue(containers.starting === pool.navigator(for: 1)?.rootViewController, "in the window, so its visit starts")
    }

    func testOnceTheSparePageHasLandedItLeavesTheWindow() {
        withSpare()

        pool.onLoaded("page-0", url: spare.absoluteString)

        XCTAssertNil(containers.starting)
        XCTAssertEqual(pool.state.warmHostId, 1)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertFalse(pool.state.canGoBack)
    }

    func testAPageLoadingBehindStaysInTheWindowAsItLandsAndLeavesOnceOutOfSightAgain() throws {
        withSpare()
        pool.onLoaded("page-0", url: spare.absoluteString)
        let page = try XCTUnwrap(pool.navigator(for: 1)?.rootViewController)
        XCTAssertFalse(containers.isInWindow(page), "precondition: the spare left the window once it landed")

        pool.navigate(inbox)
        XCTAssertTrue(containers.isInWindow(page), "loading behind, so it draws")
        pool.onLoaded("page-0", url: inbox.absoluteString)
        drainMainQueue()
        XCTAssertEqual(pool.state.currentHostId, 1, "precondition: inbox came forward")
        XCTAssertTrue(containers.isInWindow(page))

        XCTAssertTrue(pool.back())
        assertEventually("inbox to leave the window, so it knows it's hidden") { !self.containers.isInWindow(page) }
    }

    func testAPageBroughtBackMayRefreshSoTheSpareWaitsUntilItSaysAgainThatItHasFinished() throws {
        pool.options.waitsForSettledPage = true
        switchOn()
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        openThroughSpare(inbox, "page-0")
        pool.onPageSettled("page-0", settled: true)
        assertEventually("a spare to start on Inbox") { self.pool.state.warmHostId != nil }
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoadFailed(pool.navigatorName(warm), url: spare.absoluteString)
        XCTAssertNil(pool.state.warmHostId, "precondition: the spare failed and is held back")

        XCTAssertTrue(pool.back())
        drainMainQueue(for: 0.3)
        XCTAssertNil(pool.state.warmHostId, "Home may be refreshing")

        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        assertEventually("the spare to start once Home has finished") { self.pool.state.warmHostId != nil }
    }

    func testASpareThatNeverLandsIsLetGoAndAnotherStartsOnceThePersonMovesOn() {
        pool.outOfSight.giveUpAfter = 0.05
        withSpare()

        assertEventually("the spare to go") { self.pool.state.warmHostId == nil }
        XCTAssertNil(containers.starting)
        XCTAssertNil(pool.navigator(for: 1), "its web view goes with it")
        drainMainQueue()
        XCTAssertNil(pool.state.warmHostId, "none is tried again straight away")

        pool.outOfSight.giveUpAfter = PagePoolRules.outOfSightGiveUp
        pool.navigate(inbox)
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)

        assertEventually("a new spare to start") { self.pool.state.warmHostId != nil }
    }

    func testBackThatAbandonsALoadIntoAPageAlreadySeenStartsASpareAgain() throws {
        withSpare()
        openThroughSpare(inbox, "page-0")
        XCTAssertTrue(pool.back())
        assertEventually("the next spare to start") { self.pool.state.warmHostId != nil }
        let failed = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoadFailed(pool.navigatorName(failed), url: spare.absoluteString)
        XCTAssertNil(pool.state.warmHostId, "precondition: the spare failed and is held back")

        pool.navigate(calendar)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: calendar reuses hidden Inbox")
        XCTAssertTrue(pool.back())

        assertEventually("a new spare to start") { self.pool.state.warmHostId != nil }
    }

    func testNoSpareStartsBeforeTheSiteHasThePoolOn() {
        drainMainQueue()

        XCTAssertNil(pool.state.warmHostId)
        XCTAssertNil(pool.navigator(for: 1))
    }

    func testANewPageIsAVisitWithinTheSpareRatherThanAWebViewStartingFromScratch() {
        withSpare()
        pool.onLoaded("page-0", url: spare.absoluteString)
        let spareNavigator = pool.navigator(for: 1)

        pool.navigate(inbox)

        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertTrue(pool.navigator(for: 1) === spareNavigator)
        XCTAssertTrue(spy(1)?.evaluated.contains { $0.contains("visitLocationWithOptionsAndRestorationIdentifier") } ?? false)
        XCTAssertTrue(containers.loading === spareNavigator?.rootViewController)
    }

    func testOnceTheSparesPageComesForwardAnotherSpareStarts() {
        withSpare()
        pool.onLoaded("page-0", url: spare.absoluteString)
        pool.navigate(inbox)
        pool.onLoaded("page-0", url: inbox.absoluteString)

        drainMainQueue()

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertEqual(pool.state.warmHostId, 2)
    }

    func testAPageWhoseWebViewIsRebuiltAtTheSparesPageGoesBackToItAndKeepsItsPlace() {
        withSpare()
        pool.onLoaded("page-0", url: spare.absoluteString)
        pool.navigate(inbox)
        pool.onLoaded("page-0", url: inbox.absoluteString)
        drainMainQueue()
        XCTAssertEqual(pool.state.currentHostId, 1, "precondition: inbox came forward in the spare's web view")

        // Hotwire rebuilds the web view at the spare's page, and both the page and Hotwire report it.
        pool.noteSessionWebView(SpyWebView(frame: .zero, configuration: WKWebViewConfiguration()), of: 1)
        pool.onLoaded("page-0", url: spare.absoluteString)
        pool.onLoaded("page-0", url: spare.absoluteString)

        XCTAssertTrue(spy(1)?.evaluated.contains { $0.isVisit(to: "inbox") } ?? false, "it is sent back to inbox")
        XCTAssertEqual(pool.state.urlOf(1), inbox.absoluteString)
        XCTAssertEqual(pool.state.stackEntries.last?.url, inbox.absoluteString)
    }

    func testNoSpareStartsWhileAPageIsLoadingBehind() {
        // With no spare yet, a tap would visit within main, so this one opens a web view to load behind.
        pool.state.growsThroughSpare = false
        pool.navigate(inbox)

        switchOn()
        drainMainQueue()

        XCTAssertNil(pool.state.warmHostId)
    }

    /// Goes to `url` through a spare that has landed, and waits for the next spare to start.
    private func openThroughSpare(_ url: URL, _ name: String) {
        if let warm = pool.state.warmHostId { pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString) }
        pool.navigate(url)
        pool.onLoaded(name, url: url.absoluteString)
        drainMainQueue()
    }

    func testASpareStillStartingIsPassedOverSoTheTapReusesAPageThatHasStartedRatherThanWait() {
        withSpare()
        openThroughSpare(inbox, "page-0")

        pool.navigate(calendar)

        XCTAssertEqual(pool.state.loadingHostId, PagePool.mainHostId, "main has started, the new spare hasn't")
        XCTAssertEqual(pool.state.warmHostId, 2, "the spare keeps starting for the next tap")
    }

    func testATapWhileTheSpareIsStartingLeavesTheSpareInTheWindowSoItsLoadGoesOn() throws {
        withSpare()
        openThroughSpare(inbox, "page-0")
        let starting = try XCTUnwrap(pool.state.warmHostId.flatMap { pool.navigator(for: $0)?.rootViewController })

        pool.navigate(calendar)

        let loading = try XCTUnwrap(pool.state.loadingHostId.flatMap { pool.navigator(for: $0)?.rootViewController })
        XCTAssertTrue(containers.isInWindow(loading), "the page tapped loads behind")
        XCTAssertTrue(containers.isInWindow(starting), "and the spare keeps loading behind it")
        XCTAssertFalse(starting.view.isUserInteractionEnabled)
    }

    func testOnAFullPoolNoPageIsLetGoForASpareAndTheNextNewPageReusesTheOneSeenLongestAgo() {
        pool.state.capacity = 3
        withSpare()
        openThroughSpare(inbox, "page-0")
        openThroughSpare(calendar, "page-1")

        XCTAssertNil(pool.state.warmHostId, "the spare only takes a free navigator")
        XCTAssertNotNil(pool.state.hiddenHostAt(inbox.absoluteString), "inbox is still kept")

        pool.navigate(URL(string: "https://app.example.com/app/settings")!)

        XCTAssertEqual(pool.state.loadingHostId, PagePool.mainHostId, "main, the hidden page seen longest ago, gives its web view")
        XCTAssertNotNil(pool.state.hiddenHostAt(inbox.absoluteString), "inbox is still kept")
    }

    func testWithASpareAlreadyWaitingAPageComingForwardLetsNoOtherPageGo() {
        pool.state.capacity = 3
        withSpare()
        openThroughSpare(inbox, "page-0")
        let warm = pool.state.warmHostId

        XCTAssertTrue(pool.back())
        drainMainQueue()

        XCTAssertEqual(pool.state.warmHostId, warm)
        XCTAssertNotNil(pool.state.hiddenHostAt(inbox.absoluteString), "inbox is still kept")
    }

    func testAPoolOfTwoKeepsNoSpareOnceBothItsPagesAreUsed() {
        pool.state.capacity = 2
        withSpare()
        openThroughSpare(inbox, "page-0")

        XCTAssertNil(pool.state.warmHostId)
    }

    func testTheNextSpareStartsAsSoonAsTheSparesPageComesForward() {
        pool.outOfSight.quietDelay = 60
        withSpare()
        openThroughSpare(inbox, "page-0")

        XCTAssertEqual(pool.state.warmHostId, 2, "it doesn't wait for the app to be quiet")
    }

    func testTheSpareGoesFirstWhenIOSAsksForMemoryBack() {
        withSpare()

        pool.onMemoryWarning()

        XCTAssertNil(pool.state.warmHostId)
        XCTAssertNil(pool.navigator(for: 1))
    }

    func testTheSpareGoesWhenTheAppLeavesTheScreenAndStartsAgainWhenItComesBack() {
        withSpare()

        pool.onEnteredBackground()
        XCTAssertNil(pool.navigator(for: 1))
        drainMainQueue()
        XCTAssertNil(pool.state.warmHostId, "nothing starts while the app is away")

        pool.onWillEnterForeground()

        assertEventually("the spare to start again") { self.pool.state.warmHostId != nil }
    }

    func testTheSpareGoesWithTheSessionAsItWasLoadedUnderThePreviousOne() {
        withSpare()

        pool.onSessionChanged(from: PagePool.mainNavigatorName)

        XCTAssertNil(pool.state.warmHostId)
        XCTAssertNil(pool.navigator(for: 1))
    }

    func testALoadIntoTheSpareThatIsCancelledLetsTheSpareGo() throws {
        withSpare()
        let warm = try XCTUnwrap(pool.state.warmHostId)
        pool.onLoaded(pool.navigatorName(warm), url: spare.absoluteString)
        pool.navigate(inbox)
        XCTAssertEqual(pool.state.loadingHostId, warm, "precondition: inbox loads in the spare")

        pool.cancelLoad()

        XCTAssertNil(pool.state.hiddenHostAt(inbox.absoluteString), "nobody saw it, so it isn't kept")
        XCTAssertTrue(recorded.contains { $0.hasPrefix("let go page=\(pool.navigatorName(warm))") }, "\(recorded)")
    }

    func testASpareThatFailsToLoadHasNoErrorShownOnIt() throws {
        withSpare()
        let warm = try XCTUnwrap(pool.state.warmHostId)
        let name = pool.navigatorName(warm)
        XCTAssertTrue(pool.isHeld(PagePool.mainNavigatorName), "precondition: the page on screen would show its error")

        pool.onLoadFailed(name, url: spare.absoluteString)
        pool.onErrorShown(name)

        XCTAssertFalse(pool.isHeld(name))
        XCTAssertFalse(pool.showingError.contains(warm))
        XCTAssertNil(pool.state.warmHostId, "it isn't handed to the next tap")
        XCTAssertNil(pool.navigator(for: warm))
    }

    func testAFaultThatPutTheSpareOnScreenLeavesMainOnScreenRatherThanNothing() throws {
        PagePoolEvents.problems = { _, _ in }
        withSpare()
        let warm = try XCTUnwrap(pool.state.warmHostId)

        pool.state.onShown(warm, at: 0)
        pool.onTyping(PagePool.mainNavigatorName, typing: false)

        XCTAssertFalse(pool.switchedOn)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertNil(pool.navigator(for: warm))
        XCTAssertTrue(containers.current === pool.main.rootViewController, "the screen isn't left empty")
    }

    func testASpareWhoseScriptsChangedIsLetGo() throws {
        withSpare()
        let warm = try XCTUnwrap(pool.state.warmHostId)

        pool.onPageInvalidated(pool.navigatorName(warm), url: spare.absoluteString)

        XCTAssertNil(pool.navigator(for: warm), "its web view goes, rather than load the spare page again")
        XCTAssertTrue(recorded.contains { $0.hasPrefix("spare's scripts changed, let go") }, "\(recorded)")
        assertEventually("a new spare to start") { self.pool.state.warmHostId != nil }
    }

    func testTheSpareReportingItsPageInChangesNothing() {
        withSpare()

        pool.onPageLoaded("page-0", owner: "owner-b", keep: false, enabled: true)
        pool.onLoaded("page-0", url: spare.absoluteString)

        XCTAssertEqual(pool.state.warmHostId, 1)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertFalse(pool.state.canGoBack)
    }
}
