import XCTest

@testable import HotwirePagePool

/// The pool with every part on, as it runs in the app. The other tests switch
/// parts off to test one thing at a time; these test what happens when they meet.
final class PagePoolTogetherTests: PagePoolTestCase {
    override var keepsSpare: Bool { true }

    override func setUp() {
        super.setUp()
        pool.options.waitsForSettledPage = true
        pool.state.capacity = 4
    }

    /// Home on screen and finished loading, with the spare started and landed behind it.
    private func onHomeWithSpare() {
        switchOn()
        pool.onPageSettled(PagePool.mainNavigatorName, settled: true)
        assertEventually("the spare to start") { self.pool.state.warmHostId != nil }
        pool.onLoaded("page-0", url: spare.absoluteString)
    }

    /// Taps `url`, whose page starts loading behind Home, which stays on screen.
    @discardableResult
    private func tapAndLeaveLoading(_ url: URL) -> Int? {
        pool.navigate(url)
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId, "Home stays on screen")
        XCTAssertNotNil(pool.state.loadingHostId)
        return pool.state.loadingHostId
    }

    /// The pool has come to rest: one page on screen, and its records agree with what's shown.
    private func assertAtRest(onScreen url: URL, file: StaticString = #filePath, line: UInt = #line) {
        let current = pool.state.currentHostId
        XCTAssertNil(pool.state.loadingHostId, "nothing is loading behind", file: file, line: line)
        let startingOutOfSight = pool.outOfSight.starting.flatMap { pool.navigator(for: $0)?.rootViewController }
        XCTAssertNil(containers.loading, "nothing loads behind the page on screen", file: file, line: line)
        XCTAssertTrue(containers.starting == nil || containers.starting === startingOutOfSight,
                      "only a spare starting is in the window behind the page on screen", file: file, line: line)
        XCTAssertTrue(containers.current === pool.navigator(for: current)?.rootViewController, file: file, line: line)
        XCTAssertEqual(pool.state.urlOf(current), url.absoluteString, file: file, line: line)
        XCTAssertEqual(pool.state.stackEntries.last?.hostId, current, "back's record ends at the page on screen", file: file, line: line)
        XCTAssertEqual(pool.state.canGoBack, pool.state.stackEntries.count > 1, file: file, line: line)
        XCTAssertNotEqual(pool.state.warmHostId, current, "the spare is never the page on screen", file: file, line: line)
    }

    func testAPageThroughTheSpareComesForwardOnceReadyAndTheNextSpareWaitsUntilItHasFinishedLoading() throws {
        onHomeWithSpare()
        let inboxHost = try XCTUnwrap(tapAndLeaveLoading(inbox))

        pool.onLoaded(pool.navigatorName(inboxHost), url: inbox.absoluteString)
        drainMainQueue()

        assertAtRest(onScreen: inbox)
        XCTAssertNil(pool.state.warmHostId, "Inbox is still loading, so the next spare waits")

        pool.onPageSettled(pool.navigatorName(inboxHost), settled: true)

        assertEventually("the next spare to start") { self.pool.state.warmHostId != nil }
    }

    func testBackWhileAPageIsLoadingBehindCancelsItLeavingThePageOnScreenAlone() {
        onHomeWithSpare()
        tapAndLeaveLoading(inbox)

        XCTAssertTrue(pool.back())
        drainMainQueue()

        assertAtRest(onScreen: overview)
        XCTAssertFalse(pool.state.canGoBack)
    }

    func testASecondTapWhileAPageIsLoadingBehindWinsAndBackThenReturnsToThePageOnScreenBefore() throws {
        onHomeWithSpare()
        tapAndLeaveLoading(inbox)

        pool.navigate(calendar)
        let calendarHost = try XCTUnwrap(pool.state.loadingHostId)
        pool.onLoaded(pool.navigatorName(calendarHost), url: calendar.absoluteString)
        drainMainQueue()

        assertAtRest(onScreen: calendar)
        XCTAssertEqual(pool.state.stackEntries.map(\.url), [overview.absoluteString, calendar.absoluteString], "Inbox never came forward")

        pool.back()
        drainMainQueue()

        assertAtRest(onScreen: overview)
    }

    func testAMemoryWarningWhileAPageIsLoadingBehindLetsWhatItCanGoAndThePageStillComesForward() throws {
        onHomeWithSpare()
        let inboxHost = try XCTUnwrap(tapAndLeaveLoading(inbox))

        pool.onMemoryWarning()
        pool.onLoaded(pool.navigatorName(inboxHost), url: inbox.absoluteString)
        drainMainQueue()

        assertAtRest(onScreen: inbox)
        XCTAssertTrue(pool.state.isLive(PagePool.mainHostId), "Home, still behind, is kept")
    }

    func testSigningOutOnThePageLoadingBehindBringsItForwardAndLetsEveryOtherPageGo() throws {
        onHomeWithSpare()
        let inboxHost = try XCTUnwrap(tapAndLeaveLoading(inbox))

        pool.onSessionChanged(from: pool.navigatorName(inboxHost))
        drainMainQueue()

        XCTAssertEqual(pool.state.currentHostId, inboxHost)
        XCTAssertNil(pool.state.loadingHostId)
        XCTAssertFalse(pool.state.canGoBack, "nothing from the old session to go back to")
        XCTAssertNil(pool.state.warmHostId)
    }

    func testAVisitThePageAskedForJustBeforeTheSiteSwitchedThePoolOffIsntCarriedOut() {
        onHomeWithSpare()

        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: false)
        deliver(["action": "navigate", "url": inbox.absoluteString], from: PagePool.mainNavigatorName)

        XCTAssertFalse(pool.switchedOn)
        XCTAssertNil(pool.state.loadingHostId, "nothing loads for a pool that's off")
        XCTAssertNil(pool.state.hiddenHostAt(inbox.absoluteString))
    }
}
