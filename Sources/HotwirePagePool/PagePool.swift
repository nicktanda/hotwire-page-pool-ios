import HotwireNative
import UIKit
import WebKit

/// Keeps recently visited pages alive, each in its own web view and navigator,
/// so going back to one shows it straight away instead of loading it again. It
/// stays off until a page says the site has it switched on, so an app running
/// against an older web deploy keeps its single web view.
///
/// This is the pool's front door: everything the app, Hotwire and the pages
/// report comes in here and is passed to the part that handles it. Every way
/// in runs through `guardian`, so the pages are told what changed once it's done.
final class PagePool: PagePoolControls {
    static let mainNavigatorName = PageNavigators.mainNavigatorName
    static let mainHostId = PageNavigators.mainHostId
    static let pageHostIds = PageNavigators.pageHostIds

    /// Tests of other things switch parts off. The app runs with all of them on.
    var options = PagePoolOptions() {
        didSet { state.growsThroughSpare = options.keepsSpare }
    }

    let pages: PoolPages
    private(set) lazy var guardian: PoolGuard = PoolGuard { [unowned self] in self.afterEachWayIn() }
    private(set) lazy var guarded: Guarded = { [unowned self] work in self.guardian.callback(work) }

    private(set) lazy var loadBehind: LoadBehind = LoadBehind(
        state: pages.state,
        navigators: pages.navigators,
        show: { [unowned self] in self.navigation.show($0, landedBehind: $1) },
        showLoading: { [weak self] in self?.pages.host?.showLoading() },
        hideLoading: { [weak self] in self?.pages.host?.hideLoading() },
        guarded: guarded
    )
    private(set) lazy var outOfSight: OutOfSight = OutOfSight(pages: pages, options: { [unowned self] in self.options }, guarded: guarded)
    private(set) lazy var webViewEnds: WebViewEnds = WebViewEnds(pages: pages, outOfSight: outOfSight, guarded: guarded)
    private(set) lazy var navigation: PoolNavigation = PoolNavigation(
        pages: pages,
        loadBehind: loadBehind,
        outOfSight: outOfSight,
        webViewEnds: webViewEnds,
        guarded: guarded
    )
    private lazy var resets: PoolResets = PoolResets(pages: pages, loadBehind: loadBehind, navigation: navigation)
    private lazy var sessions: PoolSessions = PoolSessions(pages: pages, resets: resets, show: { [unowned self] in self.navigation.show($0) })
    private lazy var lifecycle: PoolLifecycle = PoolLifecycle(
        pages: pages,
        loadBehind: loadBehind,
        outOfSight: outOfSight,
        navigations: { [unowned self] in self.navigation.navigations },
        restorer: PagePoolRestorer(
            state: pages.state,
            now: { [unowned self] in self.now() },
            restartMain: { [unowned self] in self.main.route($0, options: VisitOptions(action: .replace)) },
            open: { [unowned self] in self.pages.createPage($0, at: $1) },
            show: { [unowned self] in self.navigation.show($0) }
        )
    )

    private var systemEvents: PagePoolSystemEvents?
    private lazy var returnCheck = GuardedTimer(guarded: guarded)

    init(main: Navigator, totalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        let state = PagePoolState(mainHostId: Self.mainHostId, pageHostIds: Self.pageHostIds)
        state.capacity = min(PagePoolMemory.capacity(forTotalMemory: totalMemory), 1 + Self.pageHostIds.count)
        pages = PoolPages(navigators: PageNavigators(main: main), state: state)
        state.growsThroughSpare = options.keepsSpare
        pages.justLeft = { [unowned self] in self.navigation.justLeft() }
        pages.startingOutOfSight = { [unowned self] in self.outOfSight.starting }
        pages.unsettle = { [unowned self] in self.outOfSight.onPageSettled($0, settled: false) }
        pages.setUpWebView = { [unowned self] in self.setUp($0, navigator: $1, hostId: $2, fromPopUp: $3) }
        pages.navigators.guarded = guarded
        state.isStarted = { [unowned self] in self.outOfSight.hasStarted($0) }
    }

    var state: PagePoolState { pages.state }
    var navigators: PageNavigators { pages.navigators }

    /// Adds an app's own handlers and scripts to each page's web view, with the page's name.
    var setUpPage: ((WKWebView, String) -> Void)?

    weak var host: PagePoolHost? {
        get { pages.host }
        set { pages.host = newValue }
    }

    var now: () -> TimeInterval {
        get { pages.now }
        set { pages.now = newValue }
    }

    /// When the app launches in the background, to fetch or for a notification,
    /// iOS never says it went there, so `inBackground` says it instead.
    func observeSystem(center: NotificationCenter = .default, inBackground: Bool = UIApplication.shared.applicationState == .background) {
        if inBackground { onEnteredBackground() }
        systemEvents = PagePoolSystemEvents(
            center: center,
            memoryWarning: { [weak self] in self?.onMemoryWarning() },
            enteredBackground: { [weak self] in self?.onEnteredBackground() },
            willEnterForeground: { [weak self] in self?.onWillEnterForeground() },
            signedOut: { [weak self] webView in
                guard let self else { return }
                self.onSessionChanged(from: webView.flatMap(self.navigators.name(of:)))
            }
        )
    }

    func place(in containers: PageContainers) {
        pages.containers = containers
        containers.finishedShowing = { [weak self] in self?.hasFinishedShowing($0) ?? true }
    }

    // MARK: - What the pages read

    var switchedOn: Bool { pages.markers.enabled }

    func leftScreenForALoad(_ name: String) -> Bool {
        hostId(named: name).map(navigation.leftScreenForALoad) ?? false
    }

    var hasPendingLoad: Bool { navigation.hasPendingLoad }

    func prepare(_ webView: WKWebView, for viewController: UIViewController) {
        guardian.run { pages.prepare(webView, for: viewController) }
    }

    // MARK: - What pages report

    func onPageLoaded(_ name: String, owner: String, keep: Bool, enabled: Bool) {
        guardian.run {
            guard let hostId = hostId(named: name), state.isLive(hostId) else { return }
            lifecycle.onPageReported()
            let decides = state.isInUse(hostId)
            let wasEnabled = pages.markers.enabled
            let outcome = pages.markers.onPageLoaded(hostId, owner: owner, keep: keep, enabled: enabled, decides: decides)
            if !wasEnabled, pages.markers.enabled {
                PagePoolEvents.record("switched on")
                outOfSight.whenQuiet()
            }

            switch outcome {
            case .none: return
            case .switchOff:
                // A page the user tapped switched the pool off: it comes forward and is the only page left.
                if hostId == state.loadingHostId { navigation.show(hostId) }
                resets.switchOff()
            case .letGo: pages.discard(hostId)
            case .sessionChanged: if sessions.takesSessionChange(from: name) { sessions.dropOtherSessions(from: name) }
            }
        }
    }

    func onRefreshingInPlace(_ name: String) {
        guardian.run { hostId(named: name).map(pages.refreshes.start) }
    }

    func onRefreshEnded(_ name: String) {
        guardian.run {
            guard let hostId = hostId(named: name) else { return }
            pages.refreshOver(hostId)
        }
    }

    func onTyping(_ name: String, typing: Bool) {
        guardian.run { hostId(named: name).map { pages.unsent.set($0, typing: typing) } }
    }

    func onPageSettled(_ name: String, settled: Bool) {
        guardian.run { hostId(named: name).map { outOfSight.onPageSettled($0, settled: settled) } }
    }

    func onPreloadsListed(_ name: String, paths: String) {
        guardian.run { hostId(named: name).map { outOfSight.onPreloadsListed($0, paths: paths) } }
    }

    /// The page on screen changed something, such as by sending a form. The
    /// next page visited is fetched fresh, so it shows the change and any
    /// message left for it.
    func onDataChanged(_ name: String) {
        guardian.run {
            guard let hostId = hostId(named: name), state.isInUse(hostId) else { return }
            navigation.nextVisitFresh = true
        }
    }

    /// Whether a failed visit was the page refreshing itself in place, in which case it keeps what it was showing.
    func takeFailedRefresh(_ name: String) -> Bool {
        guardian.run {
            guard let hostId = hostId(named: name), pages.refreshOver(hostId) else { return false }
            PagePoolEvents.record("refresh failed, page kept", ("page", name))
            return true
        }
    }

    /// Loads the page on screen again from scratch. Used for a page that hasn't
    /// said it is safe to refresh in place, since a Turbo refresh would morph it.
    /// With the pool off, as after a fault, the site may still have rested the
    /// page's live updates, so the page still catches up, through Hotwire alone.
    /// The page was told yes from the answers it last had, so one that has left
    /// the screen, or that a tap has started a load behind since, is told no.
    func reloadPage(_ name: String) {
        guardian.run {
            guard let hostId = hostId(named: name) else { return }
            guard hostId == state.currentHostId else { return turnDownReload(hostId) }
            guard pages.markers.enabled else {
                PagePoolEvents.record("reload with the pool off", ("page", name))
                return navigators.reloadFromScratch(hostId)
            }
            // The page the person tapped is loading behind it, and is about to replace it.
            if state.loadingHostId != nil {
                PagePoolEvents.record("not reloaded, a page is loading", ("page", name))
                return turnDownReload(hostId)
            }
            PagePoolEvents.record("reload", ("page", name), ("url", navigators.webView(for: hostId)?.url))
            pages.loadingFromScratch(hostId)
            navigators.reloadFromScratch(hostId)
        }
    }

    private func turnDownReload(_ hostId: Int) {
        navigators.webView(for: hostId)?.evaluateJavaScript(PageScripts.reloadTurnedDown, completionHandler: nil)
    }

    func onErrorShown(_ name: String) {
        guardian.run { hostId(named: name).map(navigation.onErrorShown) }
    }

    /// A new document starts without the pool's answers, so it's told them, and
    /// it hasn't finished loading whatever the one before it said.
    func onDocumentStarted(_ name: String) {
        guardian.run {
            guard let hostId = hostId(named: name) else { return }
            pages.unsettle(hostId)
            pages.publish(to: hostId)
        }
    }

    func onLoaded(_ name: String, url: String) {
        guardian.run {
            guard let hostId = hostId(named: name) else { return }
            pages.publish(to: hostId)
            navigation.onLoaded(hostId, url: url)
        }
    }

    func onLoadFailed(_ name: String, url: String, inPage: Bool = false) {
        guardian.run {
            guard let hostId = hostId(named: name) else { return }
            navigation.onLoadFailed(hostId, name: name, url: url, inPage: inPage)
        }
    }

    func onPageInvalidated(_ name: String, url: String) {
        guardian.run { hostId(named: name).map { navigation.onPageInvalidated($0, url: url) } }
    }

    // MARK: - Navigating

    func backFrom(_ name: String) {
        guardian.run {
            navigation.backFrom(name)
        }
    }

    func cancelLoad() {
        guardian.run {
            navigation.cancelLoad()
        }
    }

    /// Goes to `url`, fetched fresh rather than shown from a kept page. For a
    /// notification or link, which is about something that happened since.
    func navigateFresh(_ url: URL) {
        guardian.run {
            navigation.nextVisitFresh = true
            navigation.navigate(url)
        }
    }

    func navigate(_ url: URL) {
        guardian.run {
            navigation.navigate(url)
        }
    }

    /// What a notification or link opens is what the person came back for, so the page on screen isn't checked as well.
    func onOpenedFromOutside() {
        guardian.run { lifecycle.onOpenedFromOutside() }
    }

    @discardableResult
    func back() -> Bool {
        guardian.run { navigation.back() }
    }

    // MARK: - Sessions

    /// The user signed out or switched account. Every other page shows the old
    /// session, so they go, and main starts again out of sight.
    func onSessionChanged(from name: String? = nil) {
        guardian.run { sessions.onSessionChanged(from: name) }
    }

    func signIn(at url: URL) {
        guardian.run { resets.signIn(at: url) }
    }

    // MARK: - The app's lifecycle

    func onMemoryWarning() {
        guardian.run { lifecycle.onMemoryWarning() }
    }

    func onEnteredBackground() {
        guardian.run { lifecycle.onEnteredBackground() }
    }

    func onWillEnterForeground() {
        guardian.run {
            lifecycle.onWillEnterForeground { [returnCheck] check in returnCheck.start(after: PagePoolRules.returnCheckDelay, check) }
        }
    }

    /// For tests: what would be saved, whether or not the pool is on.
    func restorationActivity() -> NSUserActivity { lifecycle.restorationActivity() }

    func activityToSave() -> NSUserActivity? { lifecycle.activityToSave() }

    /// Rebuilds the page on screen and the back stack saved before iOS closed the app. Call once main has started.
    func restore(from activity: NSUserActivity) {
        guardian.run { lifecycle.restore(from: activity) }
    }

    // MARK: - Private

    private func afterEachWayIn() {
        pages.publish()
        if pages.markers.enabled, pages.checkRecords() {
            guardian.run { resets.afterFault() }
        }
    }
}

extension PagePool {
    /// The page in use, on screen or loading behind, changed how every page looks, such as dark mode. Pages out of sight can't follow while their web
    /// view holds them still, so they'd show the old look for a moment. They go and load ahead again, and main starts again
    /// where it was, unless it holds typing.
    func onLookChanged(_ name: String) {
        guardian.run {
            guard pages.markers.enabled, let hostId = hostId(named: name), state.isInUse(hostId) else { return }
            outOfSight.dropSpare()
            pages.dropOldLook()
            resets.restartMainForNewLook()
            outOfSight.whenQuiet()
        }
    }
}
