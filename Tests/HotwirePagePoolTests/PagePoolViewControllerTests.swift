import HotwireNative
import UIKit
import XCTest

@testable import HotwirePagePool

@MainActor
final class PagePoolViewControllerTests: SiteTestCase {
    private var container: PagePoolViewController!
    private var pool: PagePool!

    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            let navigator = TestNavigator.make()
            pool = PagePool(main: navigator)
            container = PagePoolViewController()
            container.attach(main: navigator, pool: pool)
            pool.host = container
            pool.place(in: container.pageContainers)
            container.loadViewIfNeeded()
            container.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            container.view.layoutIfNeeded()
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            pool.onEnteredBackground()
            pool = nil
            container = nil
        }
        super.tearDown()
    }

    private var mainPage: UIViewController { pool.main.rootViewController }

    private var indicators: [UIActivityIndicatorView] {
        container.view.subviews.compactMap { $0 as? UIActivityIndicatorView }
    }

    // MARK: - Setup

    func testMainsPageIsEmbeddedAsAChild() {
        XCTAssertTrue(container.children.contains(mainPage))
        XCTAssertNotNil(mainPage.view.superview)
        XCTAssertTrue(mainPage.view.isDescendant(of: container.contentView))
    }

    func testStatusBarStyleDefersToThePageOnScreen() {
        XCTAssertTrue(container.childForStatusBarStyle === mainPage)
        XCTAssertTrue(container.childForStatusBarHidden === mainPage)
    }

    // MARK: - Live pages

    func testThePageOnScreenIsInFrontAndThePagesOutOfSightLeaveTheWindow() {
        let page = UINavigationController()
        container.pageContainers.add(page)

        container.pageContainers.show(current: page, loading: nil)

        XCTAssertNotNil(page.view.superview)
        XCTAssertNil(mainPage.view.superview, "a page out of sight leaves the window so it reports itself hidden")
        XCTAssertTrue(container.childForStatusBarStyle === page)
    }

    func testAPageLoadingStaysInTheWindowBehindThePageOnScreen() {
        let loading = UINavigationController()
        container.pageContainers.add(loading)

        container.pageContainers.show(current: mainPage, loading: loading)

        let pages = mainPage.view.superview?.subviews ?? []
        XCTAssertEqual(pages.firstIndex(of: loading.view).map { $0 < (pages.firstIndex(of: mainPage.view) ?? 0) }, true)
    }

    func testARemovedPageLeavesTheContainer() {
        let page = UINavigationController()
        container.pageContainers.add(page)
        container.pageContainers.show(current: page, loading: nil)

        container.pageContainers.remove(page)

        XCTAssertNil(page.parent)
        XCTAssertNil(page.view.superview)
    }

    // MARK: - The spinner

    func testAQuickLoadShowsNoSpinner() {
        container.showLoading()
        container.hideLoading()

        drainMainQueue(for: PagePoolRules.spinnerRevealDelay + 0.2)

        XCTAssertEqual(indicators, [])
    }

    func testTheSpinnerAppearsOnceTheLoadHasTakenAMoment() {
        container.showLoading()
        XCTAssertEqual(indicators, [], "not straight away")

        assertEventually("the spinner to appear") { !self.indicators.isEmpty }
    }

    func testAShownSpinnerGoesOnceItHasBeenUpAMoment() {
        container.showLoading()
        assertEventually("the spinner to appear") { !self.indicators.isEmpty }

        container.hideLoading()

        assertEventually("the spinner to go") { self.indicators.isEmpty }
    }

    func testTheSpinnerWaitsForTheViewToLoad() {
        let unloaded = PagePoolViewController()

        unloaded.showLoading()

        XCTAssertFalse(unloaded.isViewLoaded)
    }

    // MARK: - As the pool's host

    func testThePoolShowsAPageLoadingBehindThroughTheContainer() throws {
        pool.frames = ImmediateFrames()
        pool.options = PagePoolOptions(waitsForSettledPage: false, keepsSpare: false)

        pool.navigate(URL(string: "https://app.example.com/app/inbox")!)
        let loadingHostId = try XCTUnwrap(pool.state.loadingHostId)
        let loading = try XCTUnwrap(pool.navigator(for: loadingHostId))
        pool.onLoaded(pool.navigatorName(loadingHostId), url: "https://app.example.com/app/inbox")

        XCTAssertTrue(container.children.contains(loading.rootViewController))
        XCTAssertTrue(container.childForStatusBarStyle === loading.rootViewController)
        XCTAssertNil(mainPage.view.superview, "main has left the window")
    }
}
