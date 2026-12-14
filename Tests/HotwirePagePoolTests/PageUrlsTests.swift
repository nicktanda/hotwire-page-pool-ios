import XCTest

@testable import HotwirePagePool

final class PageUrlsTests: SiteTestCase {
    private let roster = "https://app.example.com/app/schedules/me"

    func testAnAddressWithATrailingSlashIsTheSamePage() {
        XCTAssertTrue(samePage(roster, roster + "/"))
    }

    func testTheSameQueryInAnotherOrderIsTheSamePage() {
        XCTAssertTrue(samePage(roster + "?week=2&team=5", roster + "?team=5&week=2"))
    }

    func testTheLanguageAndTimeFormatTheAppAddsDoNotMakeADifferentPage() {
        XCTAssertTrue(samePage(roster, roster + "?locale=en&time_format=24"))
    }

    func testAnotherQueryPathOrSiteIsADifferentPage() {
        XCTAssertFalse(samePage(roster + "?week=2", roster + "?week=3"))
        XCTAssertFalse(samePage(roster, "https://app.example.com/app/leave"))
        XCTAssertFalse(samePage(roster, "https://other.example.com/app/schedules/me"))
    }

    func testAMissingAddressIsNeverTheSamePage() {
        XCTAssertFalse(samePage(nil, roster))
        XCTAssertFalse(samePage(nil, nil))
    }

    func testOnlyTheAppsOwnOriginIsTheApps() {
        XCTAssertTrue(isAppUrl(roster))
        XCTAssertFalse(isAppUrl("https://other.example.com/app/overview"), "another origin")
        XCTAssertFalse(isAppUrl("https://app.example.com:8443/app/overview"), "another port")
        XCTAssertFalse(isAppUrl("http://app.example.com/app/overview"), "not over https")
        XCTAssertFalse(isAppUrl("https://example.com/app/overview"))
        XCTAssertFalse(isAppUrl("https://app.example.com.example.com/app/overview"), "only looks like the app's site")
    }

    func testTheAddressesThatSignTheUserInAreKnown() {
        XCTAssertTrue(isSignInAddress("https://app.example.com/login/auth_from_access_token/secret-token"))
        XCTAssertTrue(isSignInAddress("https://app.example.com/login/auth_from_dynamic_magic_link/magic-token"))
        XCTAssertFalse(isSignInAddress(roster))
        XCTAssertFalse(isSignInAddress("https://app.example.com/app/login"), "the page that asks for an email carries no token")
    }

    func testNoAddressSignsInUntilTheSiteNamesItsSignInPaths() {
        PagePoolSettings.read("{}")

        XCTAssertFalse(isSignInAddress("https://app.example.com/login/auth_from_access_token/secret-token"))
    }

    func testOnlyTheParametersTheSiteNamedAreIgnored() {
        PagePoolSettings.read(#"{"ignoredQueryParams":["locale"]}"#)

        XCTAssertTrue(samePage(roster, roster + "?locale=en"))
        XCTAssertFalse(samePage(roster, roster + "?time_format=24"))
    }
}
