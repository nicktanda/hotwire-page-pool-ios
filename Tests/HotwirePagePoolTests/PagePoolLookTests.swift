import XCTest

@testable import HotwirePagePool

/// When the page on screen changes how every page looks, hidden pages can't follow, so they load again in the new look.
final class PagePoolLookTests: PagePoolTestCase {
    override func setUp() {
        super.setUp()
        switchOn()
        pool.onLoaded(PagePool.mainNavigatorName, url: overview.absoluteString)
    }

    func testMainOutOfSightLoadsAgainFromScratchWhereItWas() throws {
        let scene = UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = parent
        window.isHidden = false
        parent.view.subviews.first?.frame = window.bounds
        pool.main.start()
        parent.view.layoutIfNeeded()
        drainMainQueue(for: 0.3)
        leaveInASlot()
        parent.view.layoutIfNeeded()
        drainMainQueue(for: 0.3)
        let mainWebView = try XCTUnwrap(spy(PagePool.mainHostId))
        let loadsBefore = mainWebView.loaded.count

        pool.onLookChanged("page-0")

        XCTAssertTrue(host.dropped.contains(PagePool.mainNavigatorName), "main's page was the old look")
        assertEventually("main's page to load again from scratch, not within the old page") { mainWebView.loaded.count > loadsBefore }
        XCTAssertEqual(pool.state.currentHostId, 1, "the page on screen stays")
        window.isHidden = true
    }

    func testMainOutOfSightHoldingTypingStaysAsItIs() {
        pool.onTyping(PagePool.mainNavigatorName, typing: true)
        leaveInASlot()

        pool.onLookChanged("page-0")

        XCTAssertFalse(host.dropped.contains(PagePool.mainNavigatorName))
    }

    func testMainOnScreenIsNotLoadedAgainUnderTheUser() {
        pool.onLookChanged(PagePool.mainNavigatorName)

        XCTAssertFalse(host.dropped.contains(PagePool.mainNavigatorName))
    }

    func testMainOutOfSightCannotSayEveryPagesLookChanged() {
        leaveInASlot()

        pool.onLookChanged(PagePool.mainNavigatorName)

        XCTAssertFalse(host.dropped.contains(PagePool.mainNavigatorName))
        XCTAssertTrue(pool.state.isLive(1), "the page on screen stays")
    }

    func testTheSpareLoadedInTheOldLookGoesAndANewOneStarts() {
        pool.options = PagePoolOptions(waitsForSettledPage: false, keepsSpare: true)
        pool.outOfSight.quietDelay = 0
        pool.outOfSight.spareURL = { [spare] in spare }
        pool.onPreloadsListed(PagePool.mainNavigatorName, paths: "/app/leave")
        assertEventually("a spare to start") { self.pool.state.warmHostId != nil }

        pool.onLookChanged(PagePool.mainNavigatorName)

        assertEventually("a new spare to start once the old one has gone") {
            guard let letGo = self.recorded.firstIndex(where: { $0.hasPrefix("spare let go") }),
                  let started = self.recorded.lastIndex(where: { $0.hasPrefix("spare started") }) else { return false }
            return started > letGo
        }
    }

    func testMainLoadingBehindForAVisitIsNotStartedAgainUnderIt() {
        var clock: TimeInterval = 100
        pool = makePool(totalMemory: 3 * gigabyte)
        pool.now = { clock }
        switchOn()
        pool.onPageLanded(PagePool.mainNavigatorName, overview)
        clock += 1
        leaveInASlot()
        clock += 1
        pool.navigate(roster)
        pool.onLoaded("page-1", url: roster.absoluteString)
        pool.navigate(URL(string: "https://app.example.com/app/timesheets")!)
        XCTAssertEqual(pool.state.loadingHostId, pool.state.mainHostId, "precondition: main, seen longest ago, is reused for the visit")
        let droppedBefore = host.dropped.count

        pool.onLookChanged("page-1")

        XCTAssertFalse(host.dropped.dropFirst(droppedBefore).contains(PagePool.mainNavigatorName))
        XCTAssertEqual(pool.state.loadingHostId, pool.state.mainHostId, "the visit carries on")
    }

    func testWithThePoolOffNothingGoes() {
        pool = makePool()

        pool.onLookChanged(PagePool.mainNavigatorName)

        XCTAssertFalse(recorded.contains { $0.hasPrefix("look changed") })
    }

    func testAHiddenPageHoldingTypingStays() {
        leaveInASlot()
        pool.onPageLoaded("page-0", owner: "owner-a", keep: false, enabled: true)
        pool.onTyping("page-0", typing: true)
        pool.back()
        XCTAssertTrue(pool.state.isLive(1), "precondition: leave stays hidden, holding typing")

        pool.onLookChanged(PagePool.mainNavigatorName)

        XCTAssertTrue(pool.state.isLive(1))
    }

    func testAHiddenPageWithoutTypingGoes() {
        leaveInASlot()
        pool.back()
        XCTAssertTrue(pool.state.isLive(1), "precondition: leave is kept hidden")

        pool.onLookChanged(PagePool.mainNavigatorName)

        XCTAssertFalse(pool.state.isLive(1))
    }
}
