import HotwireNative
import WebKit
import XCTest

@testable import HotwirePagePool

/// A pool on real navigators whose web views record what the pool evaluates on
/// them, with pages brought forward without waiting for a frame.
class PagePoolTestCase: SiteTestCase {
    let overview = URL(string: "https://app.example.com/app/overview")!
    let inbox = URL(string: "https://app.example.com/app/inbox")!
    let calendar = URL(string: "https://app.example.com/app/schedules/me")!
    let spare = URL(string: "https://app.example.com/app/page_pool/spare")!
    let gigabyte: UInt64 = 1024 * 1024 * 1024

    final class FakeHost: PagePoolHost {
        private(set) var shown: [String] = []
        private(set) var dropped: [String] = []
        private(set) var resets = 0
        private(set) var failed: [String] = []
        private(set) var isShowingLoading = false

        func pageShown(source: String, at url: URL?) { shown.append(source) }
        func pageDropped(source: String) { dropped.append(source) }
        func pagesReset() { resets += 1 }
        func pageFailed(source: String) { failed.append(source) }
        func showLoading() { isShowingLoading = true }
        func hideLoading() { isShowingLoading = false }
    }

    private var previousWebView: ((WKWebViewConfiguration) -> WKWebView)!
    var host: FakeHost!
    var pool: PagePool!

    /// Where the pool puts the pages it opens. Main's own page belongs to the scene, so it isn't added here.
    private(set) var containers: PageContainers!
    private(set) var parent: UIViewController!

    private var previousProblems: ((PagePoolEvents.Kind, String) -> Void)!
    private var previousSink: ((String) -> Void)!

    private(set) var recorded: [String] = []

    override func setUp() {
        super.setUp()
        // A fault is a bug in the pool, so any fails the test that caused it.
        previousProblems = PagePoolEvents.problems
        PagePoolEvents.problems = { kind, line in
            if kind == .fault { XCTFail("the pool reported a fault: \(line)") }
        }
        previousSink = PagePoolEvents.sink
        PagePoolEvents.sink = { [weak self] in self?.recorded.append($0) }
        previousWebView = Hotwire.config.makeCustomWebView
        Hotwire.config.makeCustomWebView = { SpyWebView(frame: .zero, configuration: $0) }
        host = FakeHost()
        parent = UIViewController()
        parent.loadViewIfNeeded()
        let contentView = UIView()
        parent.view.addSubview(contentView)
        containers = PageContainers(parent: parent, contentView: contentView)
        pool = makePool()
        if keepsSpare {
            // The spare starts as soon as it may, at a page of its own.
            pool.outOfSight.quietDelay = 0
            pool.outOfSight.spareURL = { [spare] in spare }
        }
    }

    /// XCTest keeps every test case until the run ends, so each pool is stopped
    /// (see `makePool`) and let go here, or its timers would fire in later tests.
    override func tearDown() {
        PageMarkers.faultedThisRun = false
        pool = nil
        host = nil
        containers = nil
        parent = nil
        PagePoolEvents.problems = previousProblems
        PagePoolEvents.sink = previousSink
        Hotwire.config.makeCustomWebView = previousWebView
        super.tearDown()
    }

    /// Whether these tests have the pool keep a spare, which then starts as
    /// soon as it may, at `spare`. Without one, a tap opens a new web view, as
    /// these tests expect; PagePoolSpareTests covers the spare.
    var keepsSpare: Bool { false }

    /// Forgets what the pool has recorded so far, so the test checks only what it records from here.
    func recordFromHere() {
        recorded.removeAll()
    }

    func makePool(totalMemory: UInt64 = 8 * 1024 * 1024 * 1024) -> PagePool {
        let pool = PagePool(
            main: Navigator(configuration: .init(name: "main", startLocation: overview)),
            totalMemory: totalMemory
        )
        pool.options = PagePoolOptions(waitsForSettledPage: false, keepsSpare: keepsSpare)
        pool.host = host
        pool.place(in: containers)
        pool.frames = ImmediateFrames()
        pool.onPageLanded(PagePool.mainNavigatorName, overview)
        addTeardownBlock { [weak pool] in pool?.onEnteredBackground() }
        return pool
    }

    /// The address the top screen of `navigator` was opened at.
    func screenURL(of navigator: Navigator) -> URL? {
        (navigator.rootViewController.topViewController as? Visitable)?.initialVisitableURL
    }

    func spy(_ hostId: Int) -> SpyWebView? {
        pool.navigator(for: hostId)?.session.webView as? SpyWebView
    }

    func switchOn(owner: String = "owner-a") {
        pool.onPageLoaded(PagePool.mainNavigatorName, owner: owner, keep: true, enabled: true)
    }

    func inboxInASlot() {
        pool.navigate(inbox)
        pool.onLoaded("page-0", url: inbox.absoluteString)
    }

    func deliver(_ body: [String: Any], from page: String) {
        PagePoolMessageHandler(pool: pool, pageName: page)
            .receive(body, fromTheAppsPage: true)
    }
}

extension PagePool {
    func onPageLanded(_ name: String, _ url: URL) {
        guard let hostId = hostId(named: name) else { return }
        state.onPageChanged(hostId, url: url.absoluteString)
        state.onShown(hostId, at: now())
    }
}
