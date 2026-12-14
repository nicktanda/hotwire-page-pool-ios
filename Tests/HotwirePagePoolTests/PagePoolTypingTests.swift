import XCTest

@testable import HotwirePagePool

final class PagePoolTypingTests: PagePoolTestCase {
    private let hours = URL(string: "https://app.example.com/app/hours")!

    override func setUp() {
        super.setUp()
        switchOn()
    }

    private func calendarInASlot() {
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)
    }

    func testAPageNotToBeKeptThatHoldsTypingStaysOnceTheUserLeavesIt() {
        inboxInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        pool.onTyping("page-0", typing: true)

        pool.back()

        XCTAssertTrue(pool.state.isLive(1))
    }

    func testAPageLoadedAgainFromScratchNoLongerHoldsTheTypingItsOldPageDid() {
        inboxInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        pool.onTyping("page-0", typing: true)

        pool.reloadPage("page-0")
        pool.back()

        XCTAssertFalse(pool.state.isLive(1), "dropped once left, as a page not to be kept is")
    }

    func testAPageLoadedAgainFromScratchAfterADeployNoLongerHoldsTheTypingItsOldPageDid() {
        inboxInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        pool.onTyping("page-0", typing: true)

        pool.onPageInvalidated("page-0", url: inbox.absoluteString)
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
        inboxInASlot()
        clock += 1
        calendarInASlot()
        pool.onTyping(PagePool.mainNavigatorName, typing: true)

        pool.navigate(hours)

        XCTAssertEqual(pool.state.loadingHostId, 1, "main was seen longest ago, but holds typing")
    }

    func testAMemoryWarningDropsAHiddenPageEvenWhenItHoldsTyping() {
        inboxInASlot()
        calendarInASlot()
        pool.onTyping("page-0", typing: true)

        pool.onMemoryWarning()

        XCTAssertFalse(pool.state.isLive(1), "iOS ends the app otherwise")
    }

    func testThePageOnScreenLandingWhereAKeptPageHoldingTypingIsKeepsThatCopy() {
        inboxInASlot()
        pool.onTyping("page-0", typing: true)
        pool.back()

        pool.onLoaded(PagePool.mainNavigatorName, url: inbox.absoluteString)

        XCTAssertTrue(pool.state.isLive(1))
    }

    func testGoingToThePageOnScreenWhileItHoldsTypingLeavesItAsItIs() {
        pool.onTyping(PagePool.mainNavigatorName, typing: true)

        pool.navigate(overview)

        XCTAssertFalse(spy(PagePool.mainHostId)?.evaluated.contains { $0.contains("visitLocationWithOptionsAndRestorationIdentifier") } ?? true)
    }

    func testAKeptCopyHoldingTypingIsShownRatherThanFetchedFreshAfterAChange() {
        inboxInASlot()
        pool.onTyping("page-0", typing: true)
        pool.back()
        pool.onDataChanged(PagePool.mainNavigatorName)

        pool.navigate(inbox)

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertNil(pool.state.loadingHostId)
    }

    func testTypingThatEndsNoLongerKeepsThePage() {
        inboxInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        pool.onTyping("page-0", typing: true)
        pool.onTyping("page-0", typing: false)

        pool.back()

        XCTAssertFalse(pool.state.isLive(1))
    }
}
