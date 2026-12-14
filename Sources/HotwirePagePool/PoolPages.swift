import HotwireNative
import UIKit
import WebKit

/// The pages the pool holds and the ways a page goes, shared by every part of
/// the pool. A part that needs another is handed it in PagePool, so who depends
/// on whom can be read there in one place.
final class PoolPages {
    let navigators: PageNavigators
    let state: PagePoolState
    let markers = PageMarkers()
    private(set) lazy var refreshes = RefreshesInPlace { [unowned self] in self.now() }
    let unsent = UnsentTyping()
    let recovery = WebViewRecovery()

    let preloads = PagePreloads()

    weak var host: PagePoolHost?
    weak var containers: PageContainers?

    var now: () -> TimeInterval = PoolClock.now

    // These are handed in by PagePool from the other parts.
    var justLeft: () -> (hostId: Int, until: TimeInterval)? = { nil }

    var startingOutOfSight: () -> Int? = { nil }

    var unsettle: (Int) -> Void = { _ in }

    var setUpWebView: (_ webView: WKWebView, _ navigator: Navigator, _ hostId: Int, _ fromPopUp: Bool) -> Void = { _, _, _, _ in }

    private var forgetters: [(Int) -> Void] = []

    private let preparedWebViews = NSHashTable<WKWebView>.weakObjects()

    private var published: PageScripts.Answers?

    init(navigators: PageNavigators, state: PagePoolState) {
        self.navigators = navigators
        self.state = state
        state.keptLonger = { [unowned self] hostId in
            self.state.pageIn(hostId).map { self.preloads.lists($0, today: self.state.today()) } ?? false
        }
        state.onUnseenReused = { [unowned self] in self.preloads.loadAgain($0) }
    }

    func onForget(_ forget: @escaping (Int) -> Void) {
        forgetters.append(forget)
    }

    func navigatorName(_ hostId: Int) -> String { navigators.navigatorName(hostId) }

    func hostId(named name: String) -> Int? { navigators.hostId(named: name) }

    func navigator(for hostId: Int) -> Navigator? { navigators.navigator(for: hostId) }

    // MARK: - Opening pages

    /// Hotwire builds a new web view after the old one's process ends, so this
    /// runs each time a page activates one. The page is found from the web view
    /// first, because Hotwire activates it before the screen joins the
    /// navigation stack.
    func prepare(_ webView: WKWebView, for viewController: UIViewController) {
        guard !preparedWebViews.contains(webView),
              let name = navigators.name(of: webView) ?? navigators.name(of: viewController),
              let hostId = hostId(named: name), let navigator = navigator(for: hostId) else { return }
        preparedWebViews.add(webView)
        setUpWebView(webView, navigator, hostId, webView !== navigator.session.webView)
    }

    func createPage(_ hostId: Int, at url: URL) {
        let navigator = navigators.open(hostId, at: url)
        // Set up before the first load starts, so the page has the pool's scripts from its first document.
        prepare(navigator.session.webView, for: navigator.rootViewController)
        containers?.add(navigator.rootViewController)
        navigator.start()
    }

    // MARK: - Letting pages go

    func forgetPage(_ hostId: Int) {
        forgetters.forEach { $0(hostId) }
        markers.forget(hostId)
        refreshes.end(hostId)
        unsent.forget(hostId)
    }

    func removePage(_ hostId: Int) {
        forgetPage(hostId)
        recovery.forget(hostId)
        guard let navigator = navigators.close(hostId) else { return }
        containers?.remove(navigator.rootViewController)
        host?.pageDropped(source: navigatorName(hostId))
    }

    /// Pages out of sight showing the old look go, and their tabs load ahead again. Any holding typing stay.
    func dropOldLook() {
        let toGo = state.droppable().filter { !unsent.has($0) }
        PagePoolEvents.record("look changed", ("dropping", toGo.count))
        toGo.forEach { hostId in
            // Parity deviation: Android doesn't keep the address a page was loaded ahead for, so it goes by the one it was opened for.
            if let page = state.pageIn(hostId), let url = page.loadedAheadFor ?? page.openedFor ?? page.url { preloads.loadAgain(url) }
            drop(hostId)
        }
    }

    func drop(_ hostId: Int) {
        guard hostId != state.loadingHostId else { return }
        PagePoolEvents.record("dropped", ("page", navigatorName(hostId)))
        state.drop(hostId)
        removePage(hostId)
    }

    /// Main is never dropped, so its page is forgotten instead and loads again when next visited.
    func discard(_ hostId: Int) {
        PagePoolEvents.record("let go", ("page", navigatorName(hostId)), ("url", state.urlOf(hostId)))
        if hostId == state.mainHostId { state.forget(hostId) } else { drop(hostId) }
    }

    func letGoUnlessTyping(_ hostId: Int) {
        if unsent.has(hostId) {
            PagePoolEvents.record("kept, holds typing", ("page", navigatorName(hostId)))
        } else {
            discard(hostId)
        }
    }

    // MARK: - Loading again and refreshing

    func loadingFromScratch(_ hostId: Int) {
        unsent.forget(hostId)
        unsettle(hostId)
        refreshOver(hostId)
    }

    /// Returns whether a failure now belongs to the refresh, so the page keeps what it was showing.
    @discardableResult
    func refreshOver(_ hostId: Int) -> Bool {
        refreshes.takeFailure(hostId)
    }

    // MARK: - The back stack and the screen

    func startStack() {
        let hostId = state.currentHostId
        guard let url = navigators.address(of: hostId)?.absoluteString else { return }
        state.startStack(with: hostId, url: url)
    }

    /// `cover` is a page to leave in front of the page on screen for now.
    func arrange(cover: UIViewController? = nil) {
        guard let current = navigator(for: state.currentHostId) else { return }
        let loading = state.loadingHostId.flatMap(navigator(for:))
        let starting = startingOutOfSight().flatMap(navigator(for:))
        containers?.show(current: current.rootViewController, loading: loading?.rootViewController, starting: starting?.rootViewController, cover: cover)
    }

    // MARK: - What the pages are told

    /// A page asks synchronously whether the pool will take a visit or back, but
    /// iOS can only answer a page's message later, so each page keeps a copy of the answers.
    func publish() {
        let answers = latestAnswers()
        guard answers != published else { return }
        published = answers
        let now = now()
        navigators.evaluateOnEveryPage { answers.script(for: $0, now: now) }
    }

    func publish(to hostId: Int) {
        navigators.webView(for: hostId)?.evaluateJavaScript(latestAnswers().script(for: hostId, now: now()), completionHandler: nil)
    }

    private func latestAnswers() -> PageScripts.Answers {
        let left = justLeft()
        return PageScripts.Answers(
            current: state.currentHostId,
            pendingLoad: state.loadingHostId != nil,
            switchedOn: markers.enabled,
            canGoBack: state.canGoBack,
            justLeft: left?.hostId,
            justLeftUntil: left?.until ?? 0
        )
    }

    /// Runs after every way in, so a broken rule shows up in everyday use and in every test.
    func checkRecords() -> Bool {
        guard let broken = brokenRecords() else { return false }
        PagePoolEvents.fault("the pool's records disagree: \(broken)", ("current", navigatorName(state.currentHostId)))
        return true
    }

    private func brokenRecords() -> String? {
        let current = state.currentHostId
        if !state.isLive(current) { return "the page on screen isn't one the pool holds" }
        if state.loadingHostId == current { return "the page on screen is also loading behind itself" }
        if let warm = state.warmHostId, warm == current { return "the spare is on screen" }
        if let warm = state.warmHostId, warm == state.loadingHostId { return "the spare is also loading a page" }
        if state.loadingHostId == nil, let top = state.stackEntries.last, top.hostId != current {
            return "back's record doesn't end at the page on screen"
        }
        return nil
    }
}
