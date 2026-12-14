import XCTest

@testable import HotwirePagePool

final class PagePoolSessionsTests: PagePoolTestCase {
    // MARK: - Switching on and off

    func testThePoolStaysOffUntilAPageSaysTheSiteHasItOn() {
        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: false)
        XCTAssertFalse(pool.switchedOn)

        switchOn()

        XCTAssertTrue(pool.switchedOn)
        XCTAssertTrue(spy(PagePool.mainHostId)?.evaluated.last?.contains(#""switchedOn":true"#) ?? false, "the page is told, so it hands the pool its visits")
    }

    func testTheSiteSwitchingThePoolOffLeavesOnlyThePageOnScreenWithNothingBehind() {
        switchOn()
        inboxInASlot()

        pool.onPageLoaded("page-0", owner: "owner-a", keep: true, enabled: false)

        XCTAssertFalse(pool.switchedOn)
        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertFalse(pool.state.canGoBack)
        XCTAssertTrue(spy(1)?.evaluated.last?.contains(#""switchedOn":false"#) ?? false)
    }

    func testAHiddenPageWithoutTheSwitchMarkerGoesLeavingThePoolOn() {
        switchOn()
        inboxInASlot()
        pool.navigate(calendar)
        pool.onLoaded("page-1", url: calendar.absoluteString)

        pool.onPageLoaded("page-0", owner: "owner-a", keep: true, enabled: false)

        XCTAssertTrue(pool.switchedOn)
        XCTAssertFalse(pool.state.isLive(1))
    }

    func testThePageTheUserTappedSwitchingThePoolOffComesForwardAsTheOnePageLeft() {
        switchOn()
        pool.navigate(inbox)

        pool.onPageLoaded("page-0", owner: "owner-a", keep: true, enabled: false)

        XCTAssertEqual(pool.state.currentHostId, 1)
        XCTAssertNil(pool.state.loadingHostId)
        XCTAssertFalse(pool.state.canGoBack)
    }

    func testWithThePoolSwitchedOffAPageCannotHandItAVisit() {
        deliver(["action": "navigate", "url": inbox.absoluteString], from: PagePool.mainNavigatorName)

        XCTAssertNil(pool.state.loadingHostId)
    }

    // MARK: - Sessions

    func testAPageLoadingBehindAsSomeoneElseComesForwardAndDropsEveryOtherPage() {
        switchOn()
        inboxInASlot()
        pool.navigate(calendar)

        pool.onPageLoaded("page-1", owner: "owner-b", keep: true, enabled: true)

        XCTAssertEqual(pool.state.currentHostId, 2)
        XCTAssertFalse(pool.state.isLive(1))
        XCTAssertFalse(pool.state.canGoBack)
    }

    func testAPageDroppedWhenTheSessionChangesDoesNotBringBackItsTabs() {
        switchOn()
        inboxInASlot()

        pool.onSessionChanged(from: "page-0")

        XCTAssertTrue(host.dropped.contains(PagePool.mainNavigatorName), "main's tabs are the previous session's")
    }

    // MARK: - What the pool records

    func testThePoolRecordsWhatItDecides() {
        switchOn()
        inboxInASlot()
        pool.back()

        XCTAssertTrue(recorded.contains("switched on"))
        XCTAssertTrue(recorded.contains("page loaded page=page-0 url=https://app.example.com/app/inbox new=true warm=false"))
        XCTAssertTrue(recorded.contains { $0.hasPrefix("kept page shown page=main") })
    }

    func testAnAddressIsRecordedWithoutItsQueryOrFragmentWhichCanCarryAToken() {
        switchOn()

        pool.navigate(URL(string: "https://app.example.com/app/inbox?token=secret#top")!)

        XCTAssertFalse(recorded.joined().contains("secret"))
        XCTAssertTrue(recorded.contains { $0.contains("url=https://app.example.com/app/inbox ") })
    }

    func testAnAddressThatSignsInIsRecordedWithoutItsTokenWhereverItComesUp() {
        switchOn()

        pool.navigate(URL(string: "https://app.example.com/login/auth_from_dynamic_magic_link/magic-token")!)

        XCTAssertFalse(recorded.joined().contains("magic-token"))
        XCTAssertTrue(recorded.contains { $0.contains("url=sign-in") })
    }

    func testSigningInNeverPutsTheUsersTokenInTheLog() {
        pool.signIn(at: URL(string: "https://app.example.com/login/auth_from_access_token/secret-token")!)

        XCTAssertFalse(recorded.joined().contains("secret-token"))
        XCTAssertTrue(recorded.contains("main restarted url=sign-in"))
    }
}
