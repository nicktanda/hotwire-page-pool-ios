import HotwireNative
import WebKit
import XCTest

@testable import HotwirePagePool

final class PagePoolTests: PagePoolTestCase {
    // MARK: - Pages on screen

    func testANewPageLoadsBehindThePageOnScreenWhichStaysInFront() {
        pool.navigate(inbox)

        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertEqual(containers.pages.count, 1)
        XCTAssertTrue(containers.current === pool.main.rootViewController)
        XCTAssertTrue(containers.loading === pool.navigator(for: 1)?.rootViewController)
    }

    func testAPageLoadingBehindComesForwardOnceItHasLoaded() {
        inboxInASlot()

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertNil(containers.loading)
        XCTAssertTrue(containers.current === pool.navigator(for: 1)?.rootViewController)
        XCTAssertEqual(host.shown.last, "page-0")
    }

    func testAPageThatIsNotLoadingStaysOutOfSightWhenItReportsALoad() {
        inboxInASlot()

        pool.onLoaded(PagePool.mainNavigatorName, url: overview.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, 1)
    }

    func testGoingBackShowsTheLivePageBehindAndAsksItToRefreshItself() {
        inboxInASlot()

        XCTAssertTrue(pool.back())

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertTrue(spy(PagePool.mainHostId)?.evaluated.contains { $0.contains("__pagePoolShown") } ?? false)
    }

    func testThereIsNoBackFromTheFirstPage() {
        XCTAssertFalse(pool.back())
    }

    func testEveryPageIsToldWhetherItIsOnScreen() {
        inboxInASlot()

        XCTAssertTrue(spy(1)?.evaluated.last?.contains(#""current":true"#) ?? false)
        XCTAssertTrue(spy(PagePool.mainHostId)?.evaluated.last?.contains(#""current":false"#) ?? false)
    }

    func testAPageThatNeverReportsInComesForwardAfterAWhile() {
        pool.loadTimeout = 0.05

        pool.navigate(inbox)

        assertEventually("the loading page to come forward") { self.pool.state.currentHostId == 1 }
    }

    func testAPageLoadingIntoAWebViewThatHeldAnotherWaitsToDrawRatherThanShowTheOldPage() {
        pool = makePool(totalMemory: 2 * gigabyte)
        pool.loadTimeout = 0.05
        inboxInASlot()

        pool.navigate(calendar)
        XCTAssertTrue(pool.state.loadReusesHost, "precondition: the pool is full, so main's web view is reused")
        drainMainQueue()

        XCTAssertEqual(pool.state.currentHostId, 1, "the page the user is on stays until the new one draws")
        XCTAssertEqual(pool.state.loadingHostId, PagePool.mainHostId)
    }

    func testAStalledLoadIntoAReusedWebViewCanBeAskedForAgain() {
        pool = makePool(totalMemory: 2 * gigabyte)
        pool.loadTimeout = 0.05
        inboxInASlot()
        pool.navigate(calendar)
        let stalledToken = pool.state.loadToken
        assertEventually("the load to stall") { !self.pool.loadBehind.isLoading(self.calendar.absoluteString) }

        pool.navigate(calendar)

        XCTAssertNotNil(pool.state.loadToken)
        XCTAssertNotEqual(pool.state.loadToken, stalledToken, "the load starts again")
    }

    func testGoingToThePageOnScreenAbandonsAPageLoadingBehind() {
        inboxInASlot()
        pool.navigate(calendar)

        pool.navigate(inbox)

        XCTAssertNil(pool.state.loadingHostId)
        XCTAssertEqual(pool.state.currentHostId, 1)
    }

    func testBackWhileAPageLoadsBehindAbandonsItAndStaysPut() {
        pool.navigate(inbox)

        pool.cancelLoad()

        XCTAssertNil(pool.state.loadingHostId)
        XCTAssertNil(containers.loading)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
    }

    // MARK: - Reused pages

    private func abandonInboxForCalendar(answeringVisit: Bool = true) {
        pool = makePool(totalMemory: 2 * gigabyte)
        pool.navigate(inbox)
        spy(1)?.reply = answeringVisit
        pool.navigate(calendar)
    }

    func testANewTapWhileAPageLoadsReusesItsWebViewWithAVisitInThePage() {
        abandonInboxForCalendar()

        XCTAssertEqual(pool.state.loadingHostId, 1)
        XCTAssertTrue(spy(1)?.evaluated.contains { $0.contains("visitLocationWithOptionsAndRestorationIdentifier") } ?? false)
    }

    func testALoadInThePageThatFailsIsAskedForAgainNativelyThenShownIfThatFailsToo() {
        abandonInboxForCalendar()

        pool.onLoadFailed("page-0", url: calendar.absoluteString, inPage: true)
        XCTAssertEqual(pool.state.loadingHostId, 1, "the first failure asks Hotwire for the page instead")

        pool.onLoadFailed("page-0", url: calendar.absoluteString)
        XCTAssertEqual(pool.state.currentHostId, 1, "Hotwire's own failure shows its error")
    }

    func testALoadInThePageIsAskedForAgainOnlyOnceSoASecondFailureShows() {
        abandonInboxForCalendar()

        pool.onLoadFailed("page-0", url: calendar.absoluteString, inPage: true)
        pool.onLoadFailed("page-0", url: calendar.absoluteString, inPage: true)

        XCTAssertEqual(pool.state.currentHostId, 1)
    }

    // MARK: - Setting up web views

    func testAWebViewIsSetUpOnceHoweverOftenItsScreenActivatesIt() throws {
        let webView = try XCTUnwrap(spy(PagePool.mainHostId))
        pool.prepare(webView, for: pool.main.rootViewController)
        let scripts = webView.configuration.userContentController.userScripts.count

        pool.prepare(webView, for: pool.main.rootViewController)

        XCTAssertGreaterThan(scripts, 0, "precondition: the first activation set it up")
        XCTAssertEqual(webView.configuration.userContentController.userScripts.count, scripts)
    }

    func testAWebViewIsSetUpWhenItsScreenIsNotInThePagesStackYet() throws {
        // Hotwire activates a web view before it pushes the screen showing it.
        let webView = try XCTUnwrap(pool.navigator(for: PagePool.mainHostId)?.session.webView)
        let before = webView.configuration.userContentController.userScripts.count

        pool.prepare(webView, for: UIViewController())

        XCTAssertGreaterThan(webView.configuration.userContentController.userScripts.count, before)
    }

    func testAPageThePoolOpensHasItsScriptsBeforeItsFirstLoad() throws {
        pool.navigate(inbox)

        let webView = try XCTUnwrap(pool.navigator(for: 1)?.session.webView)
        let names = webView.configuration.userContentController.userScripts.map(\.source)
        XCTAssertTrue(names.contains { $0.contains("window.PagePool") }, "the bridge is installed")
    }

    // MARK: - Whose session the pages show

    private func threePagesAsOwnerA() {
        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: true)
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)
    }

    func testAHiddenPageFirstToLoadAsSomeoneElseGoesAndThePageOnScreenThenChangesTheSession() {
        threePagesAsOwnerA()

        pool.onPageLoaded("page-0", owner: "owner-b", keep: true, enabled: true)
        XCTAssertNil(pool.navigator(for: 1))
        XCTAssertTrue(pool.state.canGoBack, "a hidden page's report changes nothing else")

        pool.onPageLoaded("page-1", owner: "owner-b", keep: true, enabled: true)

        XCTAssertFalse(pool.state.canGoBack, "the previous session's pages must not survive")
        XCTAssertEqual(pool.state.currentHostId, 2)
    }

    func testTheFirstPageToLoadSetsTheSessionWithoutDroppingAnything() {
        inboxInASlot()

        pool.onPageLoaded("page-0", owner: "owner-a", keep: true, enabled: true)
        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: true)

        XCTAssertNotNil(pool.navigator(for: 1))
        XCTAssertTrue(pool.state.canGoBack)
    }

    func testAReportFromAPageAlreadyDroppedIsIgnored() {
        threePagesAsOwnerA()
        pool.onPageLoaded("page-0", owner: "owner-b", keep: true, enabled: true)

        pool.onPageLoaded("page-0", owner: "owner-c", keep: true, enabled: true)

        XCTAssertTrue(pool.state.canGoBack)
    }

    // MARK: - Changes

    func testAfterAChangeTheNextPageVisitedLoadsFreshAndTheRestStay() {
        threePagesAsOwnerA()

        deliver(["action": "dataChanged"], from: "page-1")
        pool.navigate(inbox)

        XCTAssertNotNil(pool.state.loadingHostId, "the kept page went, so it loads again")
        XCTAssertNotNil(pool.state.urlOf(PagePool.mainHostId), "pages the user is not going to stay kept")
    }

    func testANotificationOrLinkOpeningAKeptPageLoadsItFreshKeepingTheRest() {
        threePagesAsOwnerA()

        pool.navigateFresh(inbox)

        XCTAssertNotNil(pool.state.loadingHostId, "the kept page went, so it loads again")
        XCTAssertNotNil(pool.state.urlOf(PagePool.mainHostId))
    }

    func testThePageOnScreenLandingWhereAKeptPageIsLetsTheOlderCopyGo() {
        threePagesAsOwnerA()

        pool.onLoaded("page-1", url: inbox.absoluteString)

        XCTAssertNil(pool.navigator(for: 1))
        XCTAssertEqual(pool.state.currentHostId, 2)
    }

    func testAPageLoadingBehindThatLandsWhereAKeptPageIsLetsTheOlderCopyGoOnceShown() {
        threePagesAsOwnerA()
        pool.navigate(URL(string: "https://app.example.com/app/settings")!)

        pool.onLoaded("page-2", url: inbox.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, 3)
        XCTAssertNil(pool.navigator(for: 1))
    }

    func testAPageRestoredAfterTheAppWasClosedIsStillFoundByTheAddressItWasOpenedAt() {
        pool.navigate(calendar)
        pool.onLoaded("page-0", url: "\(calendar.absoluteString)/2026-10-14")
        let activity = pool.restorationActivity()
        host = FakeHost()
        let restored = makePool()

        restored.restore(from: activity)
        restored.navigate(inbox)
        restored.onLoaded("page-1", url: inbox.absoluteString)
        restored.navigate(calendar)

        XCTAssertNil(restored.state.loadingHostId, "the restored page is just shown")
        XCTAssertEqual(restored.state.currentHostId, 1)
    }

    func testGoingBackUsesUpAChangeSoALaterVisitShowsItsKeptPage() {
        threePagesAsOwnerA()
        pool.onDataChanged("page-1")

        pool.back()
        pool.navigate(calendar)

        XCTAssertNil(pool.state.loadingHostId, "the kept page is just shown")
    }

    func testAVisitStillGoesAheadIfItsPageOnlyLeftTheScreenBecauseALoadCameForward() {
        switchOn()
        pool.navigate(inbox)
        pool.onLoaded("page-0", url: inbox.absoluteString)

        deliver(["action": "navigate", "url": calendar.absoluteString], from: PagePool.mainNavigatorName)

        XCTAssertEqual(pool.state.loadingHostId, 2)
    }

    func testCancellingALoadThatFinishedJustBeforeGoesBackToThePageTheUserWasOn() {
        switchOn()
        pool.navigate(inbox)
        pool.onLoaded("page-0", url: inbox.absoluteString)

        deliver(["action": "cancelLoad"], from: PagePool.mainNavigatorName)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
    }

    func testOnlyTheVisitStraightAfterAChangeLoadsFresh() {
        threePagesAsOwnerA()
        pool.onDataChanged("page-1")
        pool.navigate(calendar)

        pool.navigate(inbox)

        XCTAssertNil(pool.state.loadingHostId, "the kept page is just shown")
        XCTAssertEqual(pool.state.currentHostId, 1)
    }

    func testAChangeReportedByAPageOutOfSightLeavesTheNextVisitToShowAKeptPage() {
        threePagesAsOwnerA()

        pool.onDataChanged("page-0")
        pool.navigate(inbox)

        XCTAssertNil(pool.state.loadingHostId)
        XCTAssertEqual(pool.state.currentHostId, 1)
    }

    // MARK: - Pages not to be kept

    func testAPageNotToBeKeptIsDroppedOnceLeft() {
        inboxInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)

        XCTAssertTrue(pool.back())

        XCTAssertNil(pool.navigator(for: 1))
    }

    func testAPageThatLaterSaysItMayBeKeptStaysOnceLeft() {
        inboxInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        pool.onPageLoaded("page-0", owner: "owner-a", keep: true, enabled: true)

        XCTAssertTrue(pool.back())

        XCTAssertNotNil(pool.navigator(for: 1))
    }

    func testMainNotToBeKeptIsForgottenOnceLeftAsItIsNeverLetGo() {
        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: false, enabled: true)

        inboxInASlot()

        XCTAssertNil(pool.state.urlOf(PagePool.mainHostId))
    }

    func testLeavingAPageNotToBeKeptOnAFullPoolLoadsTheNextPageInItsPlaceKeepingThePageBehind() {
        pool = makePool(totalMemory: 2 * gigabyte)
        inboxInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        let mainBefore = pool.state.urlOf(PagePool.mainHostId)

        pool.navigate(calendar)

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertNil(pool.state.loadingHostId, "the next page loads in the page being left, not behind it")
        XCTAssertEqual(pool.state.urlOf(PagePool.mainHostId), mainBefore)
    }

    // MARK: - Refreshing in place

    func testAFailureLongAfterARefreshStartedIsARealOne() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        pool.onRefreshingInPlace(PagePool.mainNavigatorName)

        clock += 21

        XCTAssertFalse(pool.takeFailedRefresh(PagePool.mainNavigatorName))
    }

    func testAVisitThePoolStartsInAPageEndsItsRefresh() {
        pool.onRefreshingInPlace(PagePool.mainNavigatorName)

        pool.visitInPlace(PagePool.mainHostId, inbox.absoluteString)

        XCTAssertFalse(pool.takeFailedRefresh(PagePool.mainNavigatorName))
    }

    func testThePagesAreToldTheAnswersAgainOnlyWhenTheyChange() throws {
        switchOn()
        let main = try XCTUnwrap(spy(PagePool.mainHostId))
        let told = { main.evaluated.filter { $0.contains("__setState") }.count }
        let before = told()

        pool.onTyping(PagePool.mainNavigatorName, typing: true)
        XCTAssertEqual(told(), before, "typing changes none of the answers")

        pool.navigate(inbox)
        XCTAssertEqual(told(), before + 1, "a load is now pending, told once")
    }

    // MARK: - Errors and rebuilt web views

    func testAPageShowingHotwiresErrorIsReplacedNativelyWhenReusedSoTheErrorGoes() {
        pool.onErrorShown(PagePool.mainNavigatorName)
        let evaluatedBefore = spy(PagePool.mainHostId)?.evaluated.count ?? 0

        pool.visitInPlace(PagePool.mainHostId, inbox.absoluteString)

        XCTAssertEqual(spy(PagePool.mainHostId)?.evaluated.count, evaluatedBefore, "a visit inside the page would leave the error on top")
        XCTAssertFalse(pool.showingError.contains(PagePool.mainHostId))
    }

    func testARebuiltWebViewGoesBackToThePageItHeldOnceItHasLoaded() {
        inboxInASlot()
        let rebuilt = SpyWebView(frame: .zero, configuration: WKWebViewConfiguration())

        // Hotwire 1.2.2 rebuilds a page's web view when the app comes back and
        // finds the old one's process ended. The new web view is set up through
        // `prepare`, which notes it as here. A test can't end a web view's
        // process, so it notes the new one directly.
        pool.noteSessionWebView(rebuilt, of: 1)
        pool.onLoaded("page-0", url: calendar.absoluteString)

        XCTAssertTrue(spy(1)?.evaluated.contains { $0.isVisit(to: "inbox") } ?? false, "it is sent back to the page it held")
        XCTAssertEqual(pool.state.urlOf(1), inbox.absoluteString)
    }

    func testAFailedRefreshInPlaceIsLeftAloneOnce() {
        pool.onRefreshingInPlace(PagePool.mainNavigatorName)

        XCTAssertTrue(pool.takeFailedRefresh(PagePool.mainNavigatorName))
        XCTAssertFalse(pool.takeFailedRefresh(PagePool.mainNavigatorName))
    }

    func testARefreshThatLoadedLeavesLaterFailuresToShow() {
        pool.onRefreshingInPlace(PagePool.mainNavigatorName)

        pool.onLoaded(PagePool.mainNavigatorName, url: overview.absoluteString)

        XCTAssertFalse(pool.takeFailedRefresh(PagePool.mainNavigatorName))
    }

    // MARK: - Signing in and out

    func testSigningOutFromAPageInASlotKeepsThatPageAndDropsTheRest() {
        let center = NotificationCenter()
        pool.observeSystem(center: center)
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)

        center.post(name: .pagePoolSignedOut, object: spy(2))

        XCTAssertEqual(pool.state.currentHostId, 2)
        XCTAssertNil(pool.navigator(for: 1))
        XCTAssertFalse(pool.state.canGoBack)
        XCTAssertTrue(host.dropped.contains("page-0"))
        XCTAssertTrue(host.dropped.contains(PagePool.mainNavigatorName), "main's page belonged to the old session")
        XCTAssertEqual(screenURL(of: pool.main), Self.startURL, "main starts again at the sign-in page")
    }

    func testSigningOutStartsMainAgainEvenAfterItsAddressWasForgottenSinceItStillShowsTheOldSession() {
        let center = NotificationCenter()
        pool.observeSystem(center: center)
        inboxInASlot()
        // As when main was left on a page marked skip: its address goes, but its web view still shows the page.
        pool.state.forget(PagePool.mainHostId)

        center.post(name: .pagePoolSignedOut, object: spy(1))

        XCTAssertTrue(host.dropped.contains(PagePool.mainNavigatorName), "main still showed the previous person's page")
        XCTAssertEqual(screenURL(of: pool.main), Self.startURL, "main starts again at the sign-in page")
    }

    func testASignOutReportedByAPageOutOfSightThatIsNotLoadingChangesNothing() {
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)

        pool.onSessionChanged(from: "page-0")

        XCTAssertNotNil(pool.navigator(for: 1))
    }

    // MARK: - Visits to another origin

    func testAVisitToAnotherOriginIsNeverLoadedInThePagesWebView() throws {
        let otherOrigin = URL(string: "https://other.example.com/app/inbox")!
        let main = try XCTUnwrap(spy(PagePool.mainHostId))
        main.shownURL = overview
        let before = main.evaluated.count

        pool.visitInPlace(PagePool.mainHostId, otherOrigin.absoluteString)

        XCTAssertFalse(main.evaluated.dropFirst(before).contains { $0.contains("visitLocationWithOptionsAndRestorationIdentifier") }, "Turbo can't visit another site")
        XCTAssertNotEqual(screenURL(of: pool.main), otherOrigin, "only the app's own origin loads in its web views")
    }

    func testThePageAReusedWebViewHeldIsStillToldApartUntilItsVisitToAnotherOriginHasBegun() throws {
        pool.state.capacity = 2
        switchOn()
        inboxInASlot()
        XCTAssertTrue(pool.back())
        try XCTUnwrap(spy(1)).shownURL = inbox
        let otherOrigin = URL(string: "https://other.example.com/app/inbox")!

        pool.navigate(otherOrigin)
        XCTAssertEqual(pool.state.loadingHostId, 1, "precondition: inbox's web view is reused")
        pool.onLoaded("page-0", url: inbox.absoluteString)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "inbox's late report isn't the other origin's page landing")
        XCTAssertEqual(pool.state.loadingHostId, 1)
    }

    func testAVisitOnTheSameSiteStillGoesThroughThePagesTurbo() throws {
        let main = try XCTUnwrap(spy(PagePool.mainHostId))
        main.shownURL = overview

        pool.visitInPlace(PagePool.mainHostId, inbox.absoluteString)

        XCTAssertTrue(main.evaluated.contains { $0.isVisit(to: "/app/inbox") })
    }

    func testTheSameSiteIsTheSameSchemeHostAndPort() {
        let inbox = URL(string: "https://app.example.com/app/inbox")!
        XCTAssertTrue(sameSite(URL(string: "https://APP.example.com/app/overview"), inbox))
        XCTAssertFalse(sameSite(URL(string: "https://other.example.com/app/overview"), inbox))
        XCTAssertFalse(sameSite(URL(string: "https://app.example.com:8443/app/overview"), inbox))
        XCTAssertFalse(sameSite(URL(string: "http://app.example.com/app/overview"), inbox))
        XCTAssertTrue(sameSite(nil, inbox), "a web view with no page yet leaves the page's script to answer")
        XCTAssertTrue(sameSite(URL(string: "about:blank"), inbox))
    }

    // MARK: - Pages out of sight

    private func inboxHidden() {
        switchOn()
        inboxInASlot()
        XCTAssertTrue(pool.back())
    }

    func testOnlyThePageOnScreenMayLeaveTheAppForAnotherSite() throws {
        inboxHidden()

        XCTAssertTrue(pool.mayLeaveTheApp(from: pool.main))
        XCTAssertFalse(pool.mayLeaveTheApp(from: try XCTUnwrap(pool.navigator(for: 1))), "a page kept out of sight")
        XCTAssertTrue(pool.mayLeaveTheApp(from: TestNavigator.make()), "a navigator the pool doesn't hold, as before the pool")
    }

    func testOnlyThePageOnScreenOrThePageLoadingBehindMaySignOutOrAskForLocation() throws {
        inboxHidden()
        XCTAssertTrue(pool.isInUse(PagePool.mainNavigatorName))
        XCTAssertFalse(pool.isInUse("page-0"), "a page kept out of sight")
        XCTAssertFalse(pool.isInUse("page-9"), "a page the pool doesn't know, as it isn't on screen either")
        XCTAssertFalse(pool.isCurrent("page-9"))

        pool.navigate(calendar)
        XCTAssertTrue(pool.isInUse(pool.navigatorName(try XCTUnwrap(pool.state.loadingHostId))), "the page loading behind")
    }

    func testAPageOutOfSightIsNotOnScreenForATap() {
        inboxHidden()

        XCTAssertFalse(pool.isOnScreenForATap("page-0"))
        XCTAssertTrue(pool.isOnScreenForATap(PagePool.mainNavigatorName))
    }

    func testThePageLoadingBehindIsInUseButNotOnScreenForATap() throws {
        inboxHidden()
        pool.navigate(calendar)
        let loading = pool.navigatorName(try XCTUnwrap(pool.state.loadingHostId))

        XCTAssertTrue(pool.isInUse(loading))
        XCTAssertFalse(pool.isOnScreenForATap(loading))
    }

    // MARK: - A tap on the page that has just left the screen

    /// Main taps something just as calendar, loading behind, comes forward.
    private func calendarComesForward() throws -> Int {
        pool.navigate(calendar)
        let loading = try XCTUnwrap(pool.state.loadingHostId)
        pool.onLoaded(pool.navigatorName(loading), url: calendar.absoluteString)
        XCTAssertEqual(pool.state.currentHostId, loading, "precondition: calendar is on screen")
        return loading
    }

    func testATapArrivingJustAfterAPageLoadingBehindCameForwardStillCounts() throws {
        switchOn()
        _ = try calendarComesForward()

        XCTAssertTrue(pool.isOnScreenForATap(PagePool.mainNavigatorName))
        XCTAssertTrue(pool.mayLeaveTheApp(from: pool.main))
    }

    func testATapArrivingLongAfterItsPageLeftTheScreenIsIgnored() throws {
        switchOn()
        var clock: TimeInterval = 100
        pool.now = { clock }
        _ = try calendarComesForward()
        clock += PagePoolRules.lateTapWindow + 0.1

        XCTAssertFalse(pool.isOnScreenForATap(PagePool.mainNavigatorName))
        XCTAssertFalse(pool.mayLeaveTheApp(from: pool.main))
    }

    // MARK: - A picture held over the page on screen

    func testAPictureHeldOverThePageOnScreenWhileHotwireLoadsItIsReleasedAtTheLoadTimeout() throws {
        // Only a window in the app's scene is drawn, and a picture can only be taken of what has been drawn.
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("a picture can only be taken in a window in the app's scene, which needs a host app")
        }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = parent
        window.isHidden = false
        defer { window.isHidden = true }
        // The pages need a size for a picture to be taken of them.
        parent.view.subviews.first?.frame = window.bounds
        pool.loadTimeout = 0.2
        inboxInASlot()
        // The page on screen has been drawn, as it would have been long before in the app.
        drainMainQueue(for: 0.1)
        // Hotwire's error screen only goes with a native visit, which gives the page a new, empty screen.
        pool.onErrorShown("page-0")

        pool.visitInPlace(1, calendar.absoluteString)
        XCTAssertTrue(containers.isHoldingPicture, "the page on screen is held while Hotwire loads it")

        assertEventually("the picture to go once the load's timeout passes") { !self.containers.isHoldingPicture }
    }

    func testSigningInLeavesOnlyMain() {
        inboxInASlot()

        pool.signIn(at: calendar)

        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertNil(pool.navigator(for: 1))
        XCTAssertTrue(containers.pages.isEmpty)
        XCTAssertEqual(host.resets, 1)
        XCTAssertFalse(pool.state.canGoBack)
        XCTAssertEqual(screenURL(of: pool.main), calendar, "main starts again at the address that signs in")
    }

    // MARK: - Memory

    func testAMemoryWarningDropsEveryHiddenPage() {
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)

        pool.onMemoryWarning()

        XCTAssertNil(pool.navigator(for: 1))
        XCTAssertNotNil(pool.navigator(for: 2))
    }

    func testGoingIntoTheBackgroundKeepsEveryHiddenPage() {
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)
        pool.navigate(URL(string: "https://app.example.com/app/settings")!)
        pool.onLoaded("page-2", url: "https://app.example.com/app/settings")

        pool.onEnteredBackground()

        XCTAssertNotNil(pool.navigator(for: 1), "iOS ends its web view itself if it needs the memory")
        XCTAssertNotNil(pool.navigator(for: 2))
    }

    func testHiddenPagesStayAsTheUserMovesOn() {
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)

        pool.navigate(URL(string: "https://app.example.com/app/hours")!)

        XCTAssertTrue(pool.state.isLive(1))
    }

    // MARK: - Coming back after the app was closed

    func testThePageOnScreenAndTheWayBackComeBackAfterTheAppWasClosed() {
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)
        let stack = pool.state.stackEntries.map(\.url)
        let activity = pool.restorationActivity()

        host = FakeHost()
        let restored = makePool()
        restored.restore(from: activity)

        XCTAssertEqual(restored.state.stackEntries.map(\.url), stack)
        XCTAssertEqual(restored.state.urlOf(restored.state.currentHostId), calendar.absoluteString)
        XCTAssertNotEqual(restored.state.currentHostId, PagePool.mainHostId)
        XCTAssertTrue(restored.state.canGoBack)
    }

    func testRestoringLeavesMainAloneWhenItWasOnItsStartPage() {
        let saved = makePool()
        saved.onPageLanded(PagePool.mainNavigatorName, Self.startURL)
        let activity = saved.restorationActivity()

        let restored = makePool()
        restored.state.reset()
        restored.restore(from: activity)

        XCTAssertTrue(restored.main.rootViewController.viewControllers.isEmpty, "main already starts there, so it is not loaded twice")
    }

    func testNothingIsSavedWhileThePoolIsOffSoTheAppOpensOnItsStartPage() {
        XCTAssertFalse(pool.switchedOn, "precondition")

        XCTAssertNil(pool.activityToSave())
    }

    func testPagesBroughtBackByARestoreAreSavedAgainBeforeThePoolIsOn() {
        switchOn()
        inboxInASlot()
        let activity = pool.restorationActivity()

        host = FakeHost()
        let restored = makePool()
        restored.restore(from: activity)
        XCTAssertFalse(restored.switchedOn, "precondition: no page has reported in yet")

        XCTAssertNotNil(restored.activityToSave(), "closing again before a page reports in keeps them")
    }

    func testMainBroughtBackByARestoreIsSavedAgainUntilAPageReportsIn() {
        switchOn()
        pool.onPageLanded(PagePool.mainNavigatorName, inbox)
        let activity = pool.restorationActivity()

        host = FakeHost()
        let restored = makePool()
        restored.restore(from: activity)
        restored.onPageLanded(PagePool.mainNavigatorName, inbox)
        XCTAssertNotNil(restored.activityToSave(), "closing again before a page reports in keeps main's page")

        restored.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: false)

        XCTAssertNil(restored.activityToSave(), "a page reported the pool off, and only main is in use")
    }

    func testAnAppPageWithoutTheSessionMarkersSwitchesThePoolOffAsASiteRollbackWouldNotAsASessionChange() {
        switchOn()
        recordFromHere()

        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "", keep: true, enabled: false)

        XCTAssertFalse(pool.switchedOn)
        XCTAssertFalse(recorded.contains { $0.hasPrefix("session changed") }, "\(recorded)")
    }

    func testAPageLeftOnScreenWhenThePoolWasSwitchedOffIsStillSaved() {
        switchOn()
        inboxInASlot()

        pool.onPageLoaded("page-0", owner: "owner-a", keep: true, enabled: false)
        XCTAssertFalse(pool.switchedOn, "precondition")
        XCTAssertEqual(pool.state.currentHostId, 1, "precondition: the page on screen stays")

        XCTAssertNotNil(pool.activityToSave())
    }

    func testAPageRestoredWhileTheSiteHasThePoolOffIsntSavedAgainOnceAPageReportsIn() {
        switchOn()
        inboxInASlot()
        let activity = pool.restorationActivity()
        let restored = makePool()
        restored.restore(from: activity)
        XCTAssertNotEqual(restored.state.currentHostId, PagePool.mainHostId, "precondition: inbox is back on screen")
        XCTAssertNotNil(restored.activityToSave(), "kept until a page reports in")

        restored.onPageLoaded(restored.navigatorName(restored.state.currentHostId), owner: "owner-a", keep: true, enabled: false)

        XCTAssertNil(restored.activityToSave(), "the site has the pool off, so the app opens on its start page next time, as before the pool")
    }

    func testThePagesAreSavedOnceThePoolIsOn() {
        switchOn()

        XCTAssertNotNil(pool.activityToSave())
    }

    func testRestoringSendsMainBackToItsOwnPage() {
        pool.onPageLanded(PagePool.mainNavigatorName, inbox)
        let activity = pool.restorationActivity()

        let restored = makePool()
        restored.restore(from: activity)

        XCTAssertEqual(screenURL(of: restored.main), inbox)
    }

    // MARK: - With the real container

    @MainActor
    func testAPageLeavingTheScreenIsSwitchedAwayFromAsATabSoItKeepsWhatItIsShowing() throws {
        let container = PagePoolViewController()
        container.attach(main: pool.main, pool: pool)
        pool.host = container
        pool.place(in: container.pageContainers)
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = container
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        pool.main.start()
        assertEventually("main to show its page") { self.pool.main.rootViewController.topViewController is VisitableViewController }
        let mainPage = try XCTUnwrap(pool.main.rootViewController.topViewController as? VisitableViewController)
        assertEventually("Hotwire to finish showing main's page") { self.pool.hasFinishedShowing(mainPage) }

        pool.navigate(inbox)
        assertEventually("the new page to have its screen") { self.pool.navigator(for: 1)?.rootViewController.topViewController is VisitableViewController }
        let slotPage = try XCTUnwrap(pool.navigator(for: 1)?.rootViewController.topViewController as? VisitableViewController)
        pool.onLoaded("page-0", url: inbox.absoluteString)
        XCTAssertEqual(mainPage.disappearReason, .tabDeselected, "Hotwire would otherwise restore it over its next load")
        assertEventually("Hotwire to finish showing the new page") { self.pool.hasFinishedShowing(slotPage) }

        pool.back()
        assertEventually("main to come back as a tab, not restored to where it was") { mainPage.appearReason == .tabSelected }
        XCTAssertEqual(slotPage.disappearReason, .tabDeselected)
    }

    @MainActor
    func testMainHiddenByARestoreBeforeItAppearedIsFinishedByHotwireWhenTheUserGoesBack() throws {
        inboxInASlot()
        let activity = pool.restorationActivity()
        host = FakeHost()
        let restored = makePool()
        let container = PagePoolViewController()
        container.attach(main: restored.main, pool: restored)
        restored.host = container
        restored.place(in: container.pageContainers)
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = container
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        restored.main.start()
        restored.restore(from: activity)
        XCTAssertNotEqual(restored.state.currentHostId, PagePool.mainHostId)
        let mainPage = try XCTUnwrap(restored.main.rootViewController.topViewController)

        restored.back()

        assertEventually("Hotwire to finish showing main's page") {
            restored.main.session.topmostVisitable?.visitableViewController === mainPage
        }
    }

    // MARK: - The page's own messages

    func testThePoolSwitchesOnOnlyOnceAPageSaysTheSiteHasItOn() {
        XCTAssertFalse(pool.switchedOn)

        deliver(["action": "pageLoaded", "owner": "owner-a", "keep": true, "enabled": true], from: PagePool.mainNavigatorName)

        XCTAssertTrue(pool.switchedOn)
    }

    func testAPageSayingItIsRefreshingInPlaceHasItsFailureLeftAlone() {
        deliver(["action": "refreshingInPlace"], from: PagePool.mainNavigatorName)

        XCTAssertTrue(pool.takeFailedRefresh(PagePool.mainNavigatorName))
    }

    func testOnlyThePageOnScreenCanHandTheAppAVisit() {
        var clock: TimeInterval = 100
        pool.now = { clock }
        switchOn()
        inboxInASlot()
        clock += 2

        deliver(["action": "navigate", "url": calendar.absoluteString], from: PagePool.mainNavigatorName)
        XCTAssertNil(pool.state.loadingHostId)

        deliver(["action": "navigate", "url": calendar.absoluteString], from: "page-0")
        XCTAssertEqual(pool.state.loadingHostId, 2)
    }

    func testAPagesLoadReportBringsItForward() {
        pool.navigate(inbox)

        deliver(["action": "loaded", "url": inbox.absoluteString], from: "page-0")

        XCTAssertEqual(pool.state.currentHostId, 1)
    }

    // MARK: - A fault

    /// Breaks the pool's records, as a bug would: the back stack no longer ends at the page on screen.
    private func breakTheRecords() {
        pool.state.restore(livePages: [], entries: [StackEntry(url: calendar.absoluteString, hostId: 5)], currentHostId: pool.state.currentHostId)
    }

    func testWhenThePoolsRecordsDisagreeItSwitchesItselfOffLeavingOnlyThePageOnScreen() {
        var faults: [String] = []
        PagePoolEvents.problems = { kind, line in if kind == .fault { faults.append(line) } }
        switchOn()
        inboxInASlot()
        XCTAssertTrue(pool.back())
        XCTAssertTrue(pool.state.isLive(1))

        breakTheRecords()
        pool.onTyping(PagePool.mainNavigatorName, typing: false)

        XCTAssertEqual(faults.count, 1)
        XCTAssertFalse(pool.switchedOn)
        XCTAssertFalse(pool.state.isLive(1), "only the page on screen is left")
        XCTAssertNil(pool.navigator(for: 1))
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertTrue(recorded.contains { $0.hasPrefix("switched off after a fault") })
    }

    func testAFaultInTheRecordOfThePageOnScreenStartsMainAgainAtThatPage() throws {
        PagePoolEvents.problems = { _, _ in }
        switchOn()
        inboxInASlot()
        XCTAssertTrue(pool.back())

        // Inbox's record goes while its web view stays, then inbox is put back on screen.
        pool.state.drop(1)
        pool.state.onShown(1, at: 0)
        XCTAssertNotNil(pool.navigator(for: 1), "precondition: the page on screen is one the pool has no record of")
        pool.onTyping(PagePool.mainNavigatorName, typing: false)

        XCTAssertFalse(pool.switchedOn)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
        XCTAssertNil(pool.navigator(for: 1))
        XCTAssertEqual(screenURL(of: pool.main), inbox, "main shows the page that was on screen")
        XCTAssertTrue(containers.current === pool.main.rootViewController, "the screen isn't left empty")
    }

    func testAfterAFaultANewScenesPoolStaysOffToo() {
        PagePoolEvents.problems = { _, _ in }
        switchOn()
        breakTheRecords()
        pool.onTyping(PagePool.mainNavigatorName, typing: false)
        XCTAssertFalse(pool.switchedOn, "precondition: the fault switched the pool off")

        let nextScenes = makePool()
        nextScenes.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: true)

        XCTAssertFalse(nextScenes.switchedOn, "the app hasn't started afresh")
    }

    func testAfterAFaultThePoolStaysOffAndRefusesVisitsForTheRestOfTheRun() {
        PagePoolEvents.problems = { _, _ in }
        switchOn()
        breakTheRecords()
        pool.onTyping(PagePool.mainNavigatorName, typing: false)

        switchOn()
        deliver(["action": "navigate", "url": inbox.absoluteString], from: PagePool.mainNavigatorName)
        deliver(["action": "back"], from: PagePool.mainNavigatorName)

        XCTAssertFalse(pool.switchedOn, "a page reporting the pool on doesn't switch it back on")
        XCTAssertNil(pool.state.loadingHostId, "the visit is refused")
        XCTAssertNil(pool.navigator(for: 1))
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
    }
}

