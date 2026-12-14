import XCTest

@testable import HotwirePagePool

final class PageMarkersTests: SiteTestCase {
    private let onScreen = 1
    private let hidden = 2

    private func loaded(
        _ markers: PageMarkers,
        _ hostId: Int,
        owner: String = "owner-a",
        keep: Bool = true,
        enabled: Bool = true
    ) -> PageMarkers.Outcome {
        markers.onPageLoaded(hostId, owner: owner, keep: keep, enabled: enabled, decides: hostId == onScreen)
    }

    private func switchedOn() -> PageMarkers {
        let markers = PageMarkers()
        _ = loaded(markers, onScreen)
        return markers
    }

    func testThePoolStaysOffUntilAPageSaysTheSiteHasItOn() {
        let markers = PageMarkers()

        XCTAssertEqual(loaded(markers, onScreen, enabled: false), .none)
        XCTAssertFalse(markers.enabled)
    }

    func testTheFirstPageToLoadSaysWhoseSessionItIsWithoutChangingAnything() {
        let markers = PageMarkers()

        XCTAssertEqual(loaded(markers, onScreen), .none)
        XCTAssertTrue(markers.enabled)
    }

    func testTheSameSessionLoadingAnotherPageChangesNothing() {
        XCTAssertEqual(loaded(switchedOn(), hidden), .none)
    }

    func testThePageOnScreenShowingSomeoneElsesSessionChangesTheSession() {
        let markers = switchedOn()

        XCTAssertEqual(loaded(markers, onScreen, owner: "owner-b"), .sessionChanged)
        XCTAssertEqual(loaded(markers, hidden, owner: "owner-b"), .none, "the new session is now the one pages are measured against")
    }

    func testAHiddenPageShowingSomeoneElsesSessionOnlyGoesItself() {
        let markers = switchedOn()

        XCTAssertEqual(loaded(markers, hidden, owner: "owner-b"), .letGo)
        XCTAssertEqual(loaded(markers, onScreen), .none, "the session is still the one the page on screen showed")
    }

    func testThePageOnScreenWithoutTheSwitchMarkerSwitchesThePoolOff() {
        let markers = switchedOn()

        XCTAssertEqual(loaded(markers, onScreen, enabled: false), .switchOff)
        markers.switchOff()
        XCTAssertFalse(markers.enabled)
    }

    func testAnAppPageWithoutTheSessionMarkersOnScreenSwitchesThePoolOffWithoutChangingTheSession() {
        let markers = switchedOn()

        XCTAssertEqual(loaded(markers, onScreen, owner: "", enabled: false), .switchOff)
    }

    func testAnAppPageWithoutTheSessionMarkersOutOfSightOnlyGoesItself() {
        let markers = switchedOn()

        XCTAssertEqual(loaded(markers, hidden, owner: "", enabled: false), .letGo)
        XCTAssertTrue(markers.enabled)
        XCTAssertEqual(loaded(markers, onScreen), .none, "the session is still the one the page on screen showed")
    }

    func testAnAppPageWithoutTheSessionMarkersBeforeThePoolIsOnChangesNothing() {
        XCTAssertEqual(loaded(PageMarkers(), onScreen, owner: "", enabled: false), .none)
    }

    func testAHiddenPageWithoutTheSwitchMarkerOnlyGoesItselfLeavingThePoolOn() {
        let markers = switchedOn()

        XCTAssertEqual(loaded(markers, hidden, enabled: false), .letGo)
        XCTAssertTrue(markers.enabled)
    }

    func testAPageAskingNotToBeKeptIsKeptAgainOnceAPageThatMayBeLoadsInItsPlace() {
        let markers = switchedOn()

        _ = loaded(markers, hidden, keep: false)
        XCTAssertFalse(markers.isKept(hidden))
        _ = loaded(markers, hidden, keep: true)
        XCTAssertTrue(markers.isKept(hidden))
    }

    func testAPageThatWentNoLongerCountsAsNotToBeKept() {
        let markers = switchedOn()
        _ = loaded(markers, hidden, keep: false)

        markers.forget(hidden)

        XCTAssertTrue(markers.isKept(hidden))
    }

    func testAfterTheSessionIsForgottenTheNextPageToLoadSetsItAgain() {
        let markers = switchedOn()

        markers.forgetSession()

        XCTAssertEqual(loaded(markers, onScreen, owner: "owner-b"), .none)
    }
}
