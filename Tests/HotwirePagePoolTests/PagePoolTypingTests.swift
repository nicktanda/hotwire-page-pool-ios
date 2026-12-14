import XCTest

@testable import HotwirePagePool

final class PagePoolTypingTests: PagePoolTestCase {
    private let timesheets = URL(string: "https://app.example.com/app/timesheets")!

    override func setUp() {
        super.setUp()
        switchOn()
    }

    private func rosterInASlot() {
        pool.navigate(roster)
        pool.onLoaded("page-1", url: roster.absoluteString)
    }

    func testAPageNotToBeKeptThatHoldsTypingStaysOnceTheUserLeavesIt() {
        leaveInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        pool.onTyping("page-0", typing: true)

        pool.back()

        XCTAssertTrue(pool.state.isLive(1))
    }

    func testAPageLoadedAgainFromScratchNoLongerHoldsTheTypingItsOldPageDid() {
        leaveInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        pool.onTyping("page-0", typing: true)

        pool.reloadPage("page-0")
        pool.back()

        XCTAssertFalse(pool.state.isLive(1), "dropped once left, as a page not to be kept is")
    }

    func testAPageLoadedAgainFromScratchAfterADeployNoLongerHoldsTheTypingItsOldPageDid() {
        leaveInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        pool.onTyping("page-0", typing: true)

        pool.onPageInvalidated("page-0", url: leave.absoluteString)
        pool.back()

        XCTAssertFalse(pool.state.isLive(1), "dropped once left, as a page not to be kept is")
    }

    func testAFullPoolReusesAPageWithoutTypingBeforeTheOneSeenLongestAgo() {
        var clock: TimeInterval = 100
        pool = makePool(totalMemory: 3 * gigabyte)
        pool.now = { clock }
        switchOn()
        pool.onPageLanded(PagePool.mainNavigatorName, overview)
        clock += 1
        leaveInASlot()
        clock += 1
        rosterInASlot()
        pool.onTyping(PagePool.mainNavigatorName, typing: true)

        pool.navigate(timesheets)

        XCTAssertEqual(pool.state.loadingHostId, 1, "main was seen longest ago, but holds typing")
    }

    func testAMemoryWarningDropsAHiddenPageEvenWhenItHoldsTyping() {
        leaveInASlot()
        rosterInASlot()
        pool.onTyping("page-0", typing: true)

        pool.onMemoryWarning()

        XCTAssertFalse(pool.state.isLive(1), "iOS ends the app otherwise")
    }

    func testThePageOnScreenLandingWhereAKeptPageHoldingTypingIsKeepsThatCopy() {
        leaveInASlot()
        pool.onTyping("page-0", typing: true)
        pool.back()

        pool.onLoaded(PagePool.mainNavigatorName, url: leave.absoluteString)

        XCTAssertTrue(pool.state.isLive(1))
    }

    func testGoingToThePageOnScreenWhileItHoldsTypingLeavesItAsItIs() {
        pool.onTyping(PagePool.mainNavigatorName, typing: true)

        pool.navigate(overview)

        XCTAssertFalse(spy(PagePool.mainHostId)?.evaluated.contains { $0.contains("visitLocationWithOptionsAndRestorationIdentifier") } ?? true)
    }

    func testAKeptCopyHoldingTypingIsShownRatherThanFetchedFreshAfterAChange() {
        leaveInASlot()
        pool.onTyping("page-0", typing: true)
        pool.back()
        pool.onDataChanged(PagePool.mainNavigatorName)

        pool.navigate(leave)

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertNil(pool.state.loadingHostId)
    }

    func testTypingThatEndsNoLongerKeepsThePage() {
        leaveInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        pool.onTyping("page-0", typing: true)
        pool.onTyping("page-0", typing: false)

        pool.back()

        XCTAssertFalse(pool.state.isLive(1))
    }
}
