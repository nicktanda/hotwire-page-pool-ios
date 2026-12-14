import XCTest

@testable import HotwirePagePool

final class PagePoolEventsTests: SiteTestCase {
    private var reported: [(kind: PagePoolEvents.Kind, line: String)] = []
    private var previousProblems: ((PagePoolEvents.Kind, String) -> Void)!
    private var previousSink: ((String) -> Void)!

    override func setUp() {
        super.setUp()
        previousProblems = PagePoolEvents.problems
        previousSink = PagePoolEvents.sink
        PagePoolEvents.problems = { [weak self] in self?.reported.append(($0, $1)) }
        PagePoolEvents.sink = { _ in }
    }

    override func tearDown() {
        PagePoolEvents.problems = previousProblems
        PagePoolEvents.sink = previousSink
        super.tearDown()
    }

    func testAnEverydayDecisionIsNotReported() {
        PagePoolEvents.record("kept page shown", ("page", "page-0"))

        XCTAssertTrue(reported.isEmpty)
    }

    func testAPartThatCouldntHelpIsReportedWithItsDetails() throws {
        PagePoolEvents.fallback("load timed out", ("page", "page-1"), ("reused", true))

        let event = try XCTUnwrap(reported.first)
        XCTAssertEqual(event.kind, .fallback)
        XCTAssertEqual(event.line, "load timed out page=page-1 reused=true")
    }

    func testABugIsReportedWithItsDetails() throws {
        PagePoolEvents.fault("the pool's records disagree", ("current", "main"))

        let event = try XCTUnwrap(reported.first)
        XCTAssertEqual(event.kind, .fault)
        XCTAssertEqual(event.line, "the pool's records disagree current=main")
    }

    func testAnAddressThatCantBeReadIsntReportedAtAll() throws {
        // A port that isn't a number makes the address unreadable, so its token can't be told apart from the rest.
        // (A space no longer does: iOS 17 and later read it as %20.)
        PagePoolEvents.fallback("load timed out", ("url", "https://app.example.com:abc/app/inbox?token=abc"))
        PagePoolEvents.fallback("load timed out", ("url", URL(string: "https://app.example.com/app/inbox?token=abc")!))

        XCTAssertEqual(reported.map(\.line), [
            "load timed out url=unreadable address",
            "load timed out url=https://app.example.com/app/inbox"
        ])
    }

    func testAnAddressIsReportedWithoutWhatCouldCarryAToken() throws {
        PagePoolEvents.fallback("load timed out", ("url", "https://app.example.com/app/inbox?token=abc#here"))
        PagePoolEvents.fallback("load timed out", ("url", "https://app.example.com/login/auth_from_access_token/abc"))

        XCTAssertEqual(reported.map(\.line), [
            "load timed out url=https://app.example.com/app/inbox",
            "load timed out url=sign-in"
        ])
    }
}
