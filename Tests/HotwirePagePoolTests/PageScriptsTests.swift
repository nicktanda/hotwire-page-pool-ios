import JavaScriptCore
import XCTest

@testable import HotwirePagePool

/// Runs the scripts the pool hands its pages against a stand-in page.
final class PageScriptsTests: SiteTestCase {
    private var page: JSContext!

    override func setUp() {
        super.setUp()
        page = JSContext()
        page.exceptionHandler = { _, error in XCTFail("the script threw: \(error?.toString() ?? "")") }
        page.evaluateScript("""
        var window = this;
        var visited = [];
        var skipped = 0;
        window.__pagePoolSkipViewTransitions = function() { skipped++; };
        var document = {};
        document.baseURI = 'https://app.example.com/app/overview';
        document.documentElement = { attributes: {}, hasAttribute: function(name) { return name in this.attributes; } };
        var location = { href: 'https://app.example.com/app/overview' };
        function URL(address) { this.href = address; this.hash = ''; }
        var turboNative = { visitLocationWithOptionsAndRestorationIdentifier: function(address) { visited.push(address); } };
        var Turbo = { session: { view: { snapshotCache: { evict: function() {} } } }, navigator: { restorationIdentifier: 'r' } };
        """)
    }

    @discardableResult
    private func value(_ script: String) -> JSValue { page.evaluateScript(script) }

    private var skipped: Int32 { value("skipped").toInt32() }

    // MARK: - Visiting in place

    func testAVisitOnScreenLeavesTheSitesViewTransitionAlone() {
        XCTAssertTrue(value(PageScripts.visitInPlace("/app/inbox")).toBool())

        XCTAssertEqual(skipped, 0)
        XCTAssertEqual(value("visited.length").toInt32(), 1)
    }

    func testAVisitOutOfSightAsksThePageToSkipItsViewTransition() {
        XCTAssertTrue(value(PageScripts.visitInPlace("/app/inbox", outOfSight: true)).toBool())

        XCTAssertEqual(skipped, 1)
        XCTAssertEqual(value("visited.length").toInt32(), 1)
    }

    func testAPageWithoutThePoolsScriptIsStillVisitedOutOfSight() {
        value("delete window.__pagePoolSkipViewTransitions")

        XCTAssertTrue(value(PageScripts.visitInPlace("/app/inbox", outOfSight: true)).toBool())
        XCTAssertEqual(value("visited.length").toInt32(), 1)
    }

    func testAPageWithoutTurboReadyIsntVisited() {
        value("turboNative = undefined")

        XCTAssertFalse(value(PageScripts.visitInPlace("/app/inbox", outOfSight: true)).toBool())
        XCTAssertEqual(skipped, 0)
    }

    // MARK: - Whether a visit has settled

    private func visitStarted(to address: String) {
        value("Turbo.navigator.currentVisit = { state: 'started', location: { href: \(PageScripts.quoted(address)) } }")
    }

    func testAPageWithNoVisitUnderWayHasSettled() {
        XCTAssertTrue(value(PageScripts.visitSettled).toBool())
        value("Turbo.navigator.currentVisit = { state: 'completed', location: location }")
        XCTAssertTrue(value(PageScripts.visitSettled).toBool())
    }

    func testAVisitUnderWayHasntSettled() {
        visitStarted(to: "https://app.example.com/app/inbox")

        XCTAssertFalse(value(PageScripts.visitSettled).toBool())
    }

    func testAVisitShowingACachedCopyOfItsOwnPageHasSettled() {
        visitStarted(to: "https://app.example.com/app/overview")
        value("document.documentElement.attributes['data-turbo-preview'] = ''")

        XCTAssertTrue(value(PageScripts.visitSettled).toBool())
    }

    func testAVisitShowingACachedCopyOfAnotherPageHasntSettled() {
        visitStarted(to: "https://app.example.com/app/inbox")
        value("document.documentElement.attributes['data-turbo-preview'] = ''")

        XCTAssertFalse(value(PageScripts.visitSettled).toBool())
    }

    // MARK: - The app's origin

    func testThePageIsToldTheAppsOrigin() {
        value(PageScripts.appOrigin)

        XCTAssertEqual(value("window.__pagePoolAppOrigin").toString(), "https://app.example.com")
    }

    func testTheAppsOriginIsWrittenAsAJSONString() {
        XCTAssertEqual(PageScripts.appOrigin, #"window.__pagePoolAppOrigin = "https:\/\/app.example.com";"#)
    }

    func testTheAppsOriginKeepsAPortThatIsntTheSchemesDefault() {
        PagePoolSettings.trustOrigin(of: URL(string: "http://localhost:3000/app/home")!)

        value(PageScripts.appOrigin)

        XCTAssertEqual(value("window.__pagePoolAppOrigin").toString(), "http://localhost:3000")
    }

    func testBeforeTheAppTrustsAnOriginThePageIsToldNone() {
        PagePoolSettings.reset()

        value(PageScripts.appOrigin)

        XCTAssertEqual(value("window.__pagePoolAppOrigin").toString(), "")
    }

    func testAQuotedValueCantEndTheScriptsStringEarly() {
        let awkward = "a\"b'c\\d</script>\ne"

        XCTAssertEqual(value("(\(PageScripts.quoted(awkward)))").toString(), awkward)
    }

    // MARK: - The answers the page reads

    private func pushedState(_ answers: PageScripts.Answers, for hostId: Int) {
        value("var pushed = null; window.PagePool = { __setState: function(state) { pushed = state; } };")
        value(answers.script(for: hostId, now: 0))
    }

    func testThePageIsToldTheSitesScopeWithItsAnswers() {
        pushedState(PageScripts.Answers(current: 1, pendingLoad: false, switchedOn: true, canGoBack: true), for: 1)

        XCTAssertEqual(value("pushed.scope").toString(), "/app/")
        XCTAssertTrue(value("pushed.current").toBool())
        XCTAssertTrue(value("pushed.switchedOn").toBool())
        XCTAssertTrue(value("pushed.canGoBack").toBool())
    }

    func testBeforeTheSiteNamesAScopeThePageIsToldAnEmptyOne() {
        PagePoolSettings.read("{}")

        pushedState(PageScripts.Answers(current: 1, pendingLoad: false, switchedOn: false, canGoBack: false), for: 2)

        XCTAssertEqual(value("pushed.scope").toString(), "")
        XCTAssertFalse(value("pushed.current").toBool())
    }
}
