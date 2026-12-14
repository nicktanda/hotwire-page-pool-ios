@testable import HotwirePagePool
import XCTest

final class PagePoolSettingsTests: XCTestCase {
    override func tearDown() {
        PagePoolSettings.reset()
        super.tearDown()
    }

    func testTrustsOnlyTheStartURLsOrigin() {
        PagePoolSettings.trustOrigin(of: URL(string: "https://app.example.com/app")!)

        XCTAssertTrue(PagePoolSettings.isAppUrl("https://app.example.com/app/leave"))
        XCTAssertTrue(PagePoolSettings.isAppUrl("https://APP.example.com:443/app/leave"))
        XCTAssertFalse(PagePoolSettings.isAppUrl("http://app.example.com/app/leave"))
        XCTAssertFalse(PagePoolSettings.isAppUrl("https://app.example.com:8443/app/leave"))
        XCTAssertFalse(PagePoolSettings.isAppUrl("https://other.example.com/app/leave"))
    }

    func testReadsTheSitesSettings() {
        PagePoolSettings.trustOrigin(of: URL(string: "https://app.example.com/app")!)

        PagePoolSettings.read(#"{"scope":"/app/","sparePath":"/app/page_pool/spare","signInPaths":["/login/"],"ignoredQueryParams":["locale"]}"#)

        XCTAssertEqual(PagePoolSettings.spareURL()?.absoluteString, "https://app.example.com/app/page_pool/spare")
        XCTAssertTrue(PagePoolSettings.isInScope("/app/leave"))
        XCTAssertFalse(PagePoolSettings.isInScope("/admin"))
        XCTAssertEqual(PagePoolSettings.site.signInPaths, ["/login/"])
        XCTAssertEqual(PagePoolSettings.site.ignoredQueryParams, ["locale"])
    }

    func testKeepsItsSettingsWhenTheSiteSendsSomethingUnreadable() {
        PagePoolSettings.read(#"{"scope":"/app/"}"#)

        PagePoolSettings.read("not json")

        XCTAssertEqual(PagePoolSettings.site.scope, "/app/")
    }

    func testHasNoSpareUntilTheSiteNamesOne() {
        PagePoolSettings.trustOrigin(of: URL(string: "https://app.example.com/app")!)

        XCTAssertNil(PagePoolSettings.spareURL())
    }
}
