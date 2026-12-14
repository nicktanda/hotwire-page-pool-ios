import HotwireNative
import UIKit
import WebKit
import XCTest

@testable import HotwirePagePool

/// The failure path only reads `currentVisitableURL`, so the rest is inert.
@MainActor
private final class StubVisitable: @preconcurrency Visitable {
    let currentVisitableURL: URL
    let visitableViewController: UIViewController
    init(url: URL, viewController: UIViewController? = nil) {
        currentVisitableURL = url
        visitableViewController = viewController ?? UIViewController()
    }

    var visitableDelegate: VisitableDelegate?
    var visitableView: VisitableView { VisitableView() }
    var initialVisitableURL: URL { currentVisitableURL }

    func visitableDidRender() {}
    func showVisitableActivityIndicator() {}
    func hideVisitableActivityIndicator() {}
    func visitableDidActivateWebView(_ webView: WKWebView) {}
    func visitableWillDeactivateWebView() {}
    func visitableDidDeactivateWebView() {}
}

private final class AppsDelegate: NavigatorDelegate {
    var answer: ProposalResult = .accept
    private(set) var proposed: [URL] = []
    private(set) var failures = 0

    func handle(proposal: VisitProposal, from navigator: Navigator) -> ProposalResult {
        proposed.append(proposal.url)
        return answer
    }

    func visitableDidFailRequest(_ visitable: any Visitable, error: any Error, retryHandler: RetryBlock?) {
        failures += 1
    }
}

/// A finished visit reaches the pool through `PagePoolWebViewController`'s
/// `visitableDidRender()` override, and a failed one through
/// `PagePoolNavigator`. Both are overrides of members that already have
/// implementations, so a drifted signature compiles and the pool silently
/// stops hearing. These calls go through `any Visitable` and `any
/// NavigatorDelegate` rather than the concrete types, so they resolve the way
/// Hotwire resolves them: a method that no longer satisfies the protocol runs
/// the original and fails here.
@MainActor
final class PagePoolNavigatorTests: SiteTestCase {
    private var navigator: PagePoolNavigator!
    private var appsDelegate: AppsDelegate!
    private var opened: [URL] = []

    private var previousWebView: ((WKWebViewConfiguration) -> WKWebView)!
    private var previousViewController: ((URL) -> VisitableViewController)!
    private var previousPrefix: String?

    private let page = URL(string: "https://app.example.com/app/overview")!
    private let nextPage = URL(string: "https://app.example.com/app/inbox")!
    private let reports = "https://other.example.com/admin/reports"

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            previousWebView = Hotwire.config.makeCustomWebView
            previousViewController = Hotwire.config.defaultViewController
            previousPrefix = Hotwire.config.applicationUserAgentPrefix
            Hotwire.config.makeCustomWebView = { SpyWebView(frame: .zero, configuration: $0) }
            navigator = makeNavigator()
            appsDelegate = AppsDelegate()
            opened = []
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            navigator = nil
            appsDelegate = nil
            Hotwire.config.makeCustomWebView = previousWebView
            Hotwire.config.defaultViewController = previousViewController
            Hotwire.config.applicationUserAgentPrefix = previousPrefix
        }
        super.tearDown()
    }

    private func makeNavigator() -> PagePoolNavigator {
        let made = PagePoolNavigator(rootURL: Self.startURL)
        made.openOutside = { [weak self] in self?.opened.append($0) }
        made.rootViewController.loadViewIfNeeded()
        made.rootViewController.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        made.rootViewController.view.layoutIfNeeded()
        let pool = made.pool
        addTeardownBlock { [weak pool] in pool?.onEnteredBackground() }
        return made
    }

    private var pool: PagePool { navigator.pool }

    private var delegate: any NavigatorDelegate { navigator }

    private func proposal(_ url: String) -> VisitProposal {
        VisitProposal(url: URL(string: url)!, options: VisitOptions(), properties: [:])
    }

    // MARK: - Failed visits

    /// Hotwire is pinned to 1.2.2, whose protocol takes `error: Error`. 1.3
    /// changes it, and a method that no longer matches would never be called:
    /// Hotwire's own error screen would show and the pool would never hear.
    func testAFailedVisitReachesThePoolThroughHotwiresOwnProtocol() {
        let screen = PagePoolWebViewController(url: page)
        pool.main.rootViewController.setViewControllers([screen], animated: false)

        delegate.visitableDidFailRequest(screen, error: NSError(domain: "test", code: 1)) {}

        XCTAssertTrue(pool.showingError.contains(PagePool.mainHostId), "the pool knows main shows the error")
    }

    func testAFailedVisitIsPassedOnToTheAppsDelegate() {
        navigator.delegate = appsDelegate
        let mainPage = UIViewController()
        pool.main.rootViewController.setViewControllers([mainPage], animated: false)

        delegate.visitableDidFailRequest(StubVisitable(url: page, viewController: mainPage), error: NSError(domain: "test", code: 1)) {}

        XCTAssertEqual(appsDelegate.failures, 1)
        XCTAssertTrue(pool.showingError.contains(PagePool.mainHostId))
    }

    func testAKeptPageThatFailsToRefreshItselfKeepsWhatItShows() {
        navigator.delegate = appsDelegate
        let mainPage = UIViewController()
        pool.main.rootViewController.setViewControllers([mainPage], animated: false)
        pool.onRefreshingInPlace(PagePool.mainNavigatorName)

        delegate.visitableDidFailRequest(StubVisitable(url: page, viewController: mainPage), error: NSError(domain: "test", code: 1)) {}

        XCTAssertEqual(appsDelegate.failures, 0, "no error is shown over the page")
        XCTAssertFalse(pool.showingError.contains(PagePool.mainHostId))
    }

    func testAFailureOnAScreenThatCantShowErrorsIsSafeWithNoAppDelegate() {
        delegate.visitableDidFailRequest(StubVisitable(url: page), error: NSError(domain: "test", code: 1)) {}
    }

    // MARK: - Finished visits

    func testARenderedScreenTellsThePoolWhereItsPageIs() {
        let screen = PagePoolWebViewController(url: nextPage)
        pool.main.rootViewController.setViewControllers([screen], animated: false)
        delegate.visitableDidFailRequest(screen, error: NSError(domain: "test", code: 1)) {}
        XCTAssertTrue(pool.showingError.contains(PagePool.mainHostId), "precondition")

        screen.visitableView.activateWebView(pool.main.session.webView, forVisitable: screen)
        (screen as any Visitable).visitableDidActivateWebView(pool.main.session.webView)
        (screen as any Visitable).visitableDidRender()

        XCTAssertEqual(pool.state.urlOf(PagePool.mainHostId), nextPage.absoluteString)
        XCTAssertFalse(pool.showingError.contains(PagePool.mainHostId), "the page loaded after all")
    }

    // MARK: - Proposals

    func testAProposalOnTheAppsOriginIsAccepted() {
        [
            "https://app.example.com/app/calendars",
            "https://app.example.com/admin/reports"
        ].forEach {
            XCTAssertEqual(delegate.handle(proposal: proposal($0), from: pool.main), .accept, "\($0) should stay in the web view")
        }
        XCTAssertEqual(opened, [])
    }

    func testAProposalOnAnotherOriginLeavesTheApp() {
        [
            reports,
            "http://app.example.com/app/calendars",
            "https://app.example.com:8443/app/calendars"
        ].forEach {
            XCTAssertEqual(delegate.handle(proposal: proposal($0), from: pool.main), .reject, "\($0) should be handed to the system")
        }

        XCTAssertEqual(opened.map(\.absoluteString), [reports, "http://app.example.com/app/calendars", "https://app.example.com:8443/app/calendars"])
    }

    func testAProposalTheAppDoesNotHandleLeavesTheApp() {
        UnlaunchableURL.all.forEach {
            XCTAssertEqual(delegate.handle(proposal: proposal($0), from: pool.main), .reject, "\($0) should be handed to the system")
        }

        XCTAssertEqual(opened.map(\.absoluteString), UnlaunchableURL.all)
    }

    func testTheAppsDelegateDecidesProposalsOnTheAppsOriginOnly() {
        navigator.delegate = appsDelegate
        appsDelegate.answer = .reject

        XCTAssertEqual(delegate.handle(proposal: proposal("https://app.example.com/app/calendars"), from: pool.main), .reject)
        XCTAssertEqual(delegate.handle(proposal: proposal(reports), from: pool.main), .reject)

        XCTAssertEqual(appsDelegate.proposed, [URL(string: "https://app.example.com/app/calendars")!])
        XCTAssertEqual(opened, [URL(string: reports)!])
    }

    // MARK: - Leaving the app from a page out of sight

    /// Inbox loads behind main and comes forward at `tappedAt`, so main is kept out of sight.
    private func inboxComesForward(at tappedAt: TimeInterval) throws -> Navigator {
        pool.frames = ImmediateFrames()
        // Without a spare, inbox loads in a web view of its own and comes forward as soon as it has loaded.
        pool.options.keepsSpare = false
        pool.now = { tappedAt }
        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: true)
        pool.navigate(nextPage)
        let loading = try XCTUnwrap(pool.state.loadingHostId)
        pool.onLoaded(pool.navigatorName(loading), url: nextPage.absoluteString)
        XCTAssertEqual(pool.state.currentHostId, loading, "precondition: inbox is on screen")
        return try XCTUnwrap(pool.navigator(for: loading))
    }

    func testOnlyThePageOnScreenCanLeaveTheAppForAnotherOrigin() throws {
        let onScreen = try inboxComesForward(at: 100)
        pool.now = { 100 + PagePoolRules.lateTapWindow + 0.1 }

        XCTAssertEqual(delegate.handle(proposal: proposal(reports), from: pool.main), .reject)
        XCTAssertEqual(opened, [], "a page kept out of sight can't open Safari over the page on screen")

        XCTAssertEqual(delegate.handle(proposal: proposal(reports), from: onScreen), .reject)
        XCTAssertEqual(opened, [URL(string: reports)!])
    }

    func testALinkTappedJustBeforeItsPageMadeWayForAPageLoadingBehindStillLeavesTheApp() throws {
        _ = try inboxComesForward(at: 100)
        pool.now = { 100 + PagePoolRules.lateTapWindow }

        XCTAssertEqual(delegate.handle(proposal: proposal(reports), from: pool.main), .reject)

        XCTAssertEqual(opened, [URL(string: reports)!])
    }

    func testHotwiresRouterStopsAPageOutOfSightFromLeavingTheApp() throws {
        let onScreen = try inboxComesForward(at: 100)
        pool.now = { 100 + PagePoolRules.lateTapWindow + 0.1 }
        let check = PagePoolLeaveCheck(pool: pool)
        let away = URL(string: reports)!
        let main = configuration(named: PagePool.mainNavigatorName)
        let pageOnScreen = configuration(named: try XCTUnwrap(pool.name(of: onScreen.rootViewController)))

        XCTAssertTrue(check.matches(location: away, configuration: main), "main is out of sight")
        XCTAssertEqual(check.handle(location: away, configuration: main, navigator: pool.main), .cancel)
        XCTAssertFalse(check.matches(location: away, configuration: pageOnScreen), "the page on screen may leave")
    }

    func testHotwiresRouterLeavesTheAppsOwnAddressesAndOtherNavigatorsAlone() throws {
        _ = try inboxComesForward(at: 100)
        pool.now = { 100 + PagePoolRules.lateTapWindow + 0.1 }
        let check = PagePoolLeaveCheck(pool: pool)

        XCTAssertFalse(check.matches(location: Self.startURL, configuration: configuration(named: PagePool.mainNavigatorName)))
        XCTAssertFalse(check.matches(location: URL(string: reports)!, configuration: configuration(named: "an app's own")))
    }

    private func configuration(named name: String) -> Navigator.Configuration {
        .init(name: name, startLocation: Self.startURL)
    }

    // MARK: - Camera and microphone

    func testWithThePoolOffEveryPageAsksAsItWouldWithoutThePool() {
        XCTAssertFalse(pool.switchedOn, "precondition")

        XCTAssertEqual(navigator.mediaCaptureDecision(for: pool.main.session.webView), .prompt)
        XCTAssertEqual(navigator.mediaCaptureDecision(for: WKWebView()), .prompt)
    }

    func testOnlyThePageInUseGetsTheCameraAndMicrophone() throws {
        let mainWebView = pool.main.session.webView
        pool.frames = ImmediateFrames()
        pool.options.keepsSpare = false
        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: true)
        XCTAssertEqual(navigator.mediaCaptureDecision(for: mainWebView), .prompt)

        pool.navigate(nextPage)
        let loading = try XCTUnwrap(pool.state.loadingHostId)
        XCTAssertEqual(navigator.mediaCaptureDecision(for: try XCTUnwrap(pool.navigators.webView(for: loading))), .prompt, "the page loading behind")
        pool.onLoaded(pool.navigatorName(loading), url: nextPage.absoluteString)

        XCTAssertEqual(navigator.mediaCaptureDecision(for: pool.currentNavigator.session.webView), .prompt)
        XCTAssertEqual(navigator.mediaCaptureDecision(for: mainWebView), .deny, "main, now out of sight")
        XCTAssertEqual(navigator.mediaCaptureDecision(for: WKWebView()), .deny, "a web view that isn't one of the pool's pages")
    }

    // MARK: - Addresses opened from outside the app

    func testBeforeThePoolIsOnAnAddressOpensOnThePageOnScreenNotTheHiddenMainPage() {
        pool.frames = ImmediateFrames()
        // With no spare yet, a tap would visit within main, so this one opens a web view, putting another page on screen.
        pool.state.growsThroughSpare = false
        pool.navigate(nextPage)
        pool.onLoaded("page-0", url: nextPage.absoluteString)
        XCTAssertFalse(pool.switchedOn)
        let onScreen = pool.currentNavigator.rootViewController.viewControllers.count

        navigator.route(URL(string: "https://app.example.com/app/hours")!)

        XCTAssertGreaterThan(pool.currentNavigator.rootViewController.viewControllers.count, onScreen)
        XCTAssertTrue(pool.main.rootViewController.viewControllers.isEmpty)
    }

    func testWithThePoolOnAnAddressOnTheAppsOriginLoadsBehindThePageOnScreen() {
        pool.frames = ImmediateFrames()
        pool.options.keepsSpare = false
        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: true)

        navigator.route(nextPage)

        XCTAssertNotNil(pool.state.loadingHostId)
        XCTAssertEqual(pool.state.loadingURL, nextPage.absoluteString)
    }

    func testAnAddressOnAnotherOriginNeverReachesThePool() {
        pool.frames = ImmediateFrames()
        pool.options.keepsSpare = false
        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: true)

        navigator.route(URL(string: reports)!)

        XCTAssertNil(pool.state.loadingHostId)
        XCTAssertNil(pool.navigator(for: 1))
        XCTAssertEqual(pool.state.currentHostId, PagePool.mainHostId)
    }

    /// Whether, after a while away, the page on screen checked whether it was out of date, when `handOver` runs while the app is away.
    private func pageOnScreenChecked(whileAway handOver: () -> Void) -> Bool {
        pool.options.keepsSpare = false
        pool.frames = ImmediateFrames()
        var clock: TimeInterval = 100
        pool.now = { clock }
        pool.onPageLoaded(PagePool.mainNavigatorName, owner: "owner-a", keep: true, enabled: true)
        var recorded: [String] = []
        let previousSink = PagePoolEvents.sink
        PagePoolEvents.sink = { recorded.append($0) }
        defer { PagePoolEvents.sink = previousSink }

        pool.onEnteredBackground()
        clock += PagePoolRules.returnCheckAfter
        handOver()
        pool.onWillEnterForeground()
        drainMainQueue(for: PagePoolRules.returnCheckDelay + 0.3)

        return recorded.contains { $0.hasPrefix("back after a while away") }
    }

    func testBackAfterAWhileAwayThePageOnScreenChecksItself() {
        XCTAssertTrue(pageOnScreenChecked {})
    }

    func testAnAddressTheAppCameBackForKeepsThePageOnScreenFromCheckingItself() {
        XCTAssertFalse(pageOnScreenChecked { navigator.route(nextPage) })
    }

    // MARK: - Hotwire's settings

    func testTheUserAgentTellsTheSiteWhichPagePoolTheAppRuns() {
        XCTAssertTrue(Hotwire.config.applicationUserAgentPrefix?.contains("page-pool: \(PagePoolRules.contractVersion)") ?? false)
    }

    func testTheUserAgentKeepsWhatTheAppSetAndNamesThePoolOnce() {
        Hotwire.config.applicationUserAgentPrefix = "ExampleApp/1.0"

        _ = makeNavigator()
        _ = makeNavigator()

        XCTAssertEqual(Hotwire.config.applicationUserAgentPrefix, "ExampleApp/1.0 page-pool: \(PagePoolRules.contractVersion)")
    }

    func testEveryWebViewIsOneThePoolCanWatch() {
        Hotwire.config.makeCustomWebView = { WKWebView(frame: .zero, configuration: $0) }

        PagePoolNavigator.configureHotwire()

        XCTAssertTrue(Hotwire.config.makeCustomWebView(WKWebViewConfiguration()) is PageWebView)
    }

    func testAnAppsOwnPageWebViewIsKept() {
        PagePoolNavigator.configureHotwire()

        XCTAssertTrue(Hotwire.config.makeCustomWebView(WKWebViewConfiguration()) is SpyWebView)
    }

    func testEveryScreenReportsToThePool() {
        XCTAssertTrue(Hotwire.config.defaultViewController(page) is PagePoolWebViewController)
    }

    func testTheNavigatorTrustsItsRootsOrigin() {
        PagePoolSettings.reset()

        _ = PagePoolNavigator(rootURL: URL(string: "https://portal.example.org/home")!)

        XCTAssertTrue(isAppUrl("https://portal.example.org/inbox"))
        XCTAssertFalse(isAppUrl("https://app.example.com/app/inbox"))
    }

    // MARK: - Setting up pages

    func testTheAppSetsUpMainsWebViewEvenWhenItAsksAfterTheNavigatorIsMade() {
        var setUp: [String] = []
        navigator.setUpPage = { _, name in setUp.append(name) }

        navigator.start()

        XCTAssertEqual(setUp.first, PagePool.mainNavigatorName)
    }

    func testTheAppSetsUpEachPageTheVisitOpens() throws {
        var setUp: [String] = []
        navigator.setUpPage = { _, name in setUp.append(name) }
        pool.frames = ImmediateFrames()
        pool.options.keepsSpare = false

        pool.navigate(nextPage)

        let loading = try XCTUnwrap(pool.state.loadingHostId)
        XCTAssertTrue(setUp.contains(pool.navigatorName(loading)), "\(setUp)")
    }
}

/// Dialogs pages ask for: only the page on screen shows one, and each is answered exactly once.
final class PageDialogsTests: XCTestCase {
    private var window: UIWindow!

    override func setUp() {
        super.setUp()
        let scene = UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene
        window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
    }

    override func tearDown() {
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window = nil
        super.tearDown()
    }

    private func dialog() -> UIAlertController { UIAlertController(title: nil, message: "Sure?", preferredStyle: .alert) }

    func testThePageOnScreenShowsItsDialog() {
        let alert = dialog()

        XCTAssertTrue(PageDialogs.present(alert, over: window.rootViewController, onScreen: true))
        XCTAssertNotNil(alert.presentingViewController)
    }

    func testAPageOutOfSightGetsNoDialogOverAnotherPage() {
        let alert = dialog()

        XCTAssertFalse(PageDialogs.present(alert, over: window.rootViewController, onScreen: false))
        XCTAssertNil(alert.presentingViewController)
    }

    func testADialogWhileAnotherIsShowingIsNotShown() {
        XCTAssertTrue(PageDialogs.present(dialog(), over: window.rootViewController, onScreen: true))
        let second = dialog()

        XCTAssertFalse(PageDialogs.present(second, over: window.rootViewController, onScreen: true), "it would silently fail and never be answered")
        XCTAssertNil(second.presentingViewController)
    }

    func testADialogShowsOverWhateverScreenIsOnTop() throws {
        try XCTSkipIf(UIApplication.shared.connectedScenes.isEmpty, "a dialog is only presented from a window in the app's scene, which needs a host app")
        let sheet = UIViewController()
        sheet.modalPresentationStyle = .fullScreen
        window.rootViewController?.present(sheet, animated: false)
        drainMainQueue()
        let alert = dialog()

        XCTAssertTrue(PageDialogs.present(alert, over: window.rootViewController, onScreen: true))
        XCTAssertTrue(alert.presentingViewController === sheet)
    }

    func testADialogIsAnsweredOnlyOnce() {
        var answers: [Bool] = []
        let answer = PageDialogs.once { answers.append($0) }

        answer(false)
        answer(true)

        XCTAssertEqual(answers, [false])
    }
}
