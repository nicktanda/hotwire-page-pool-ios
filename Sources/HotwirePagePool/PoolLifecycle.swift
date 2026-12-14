import Foundation

final class PoolLifecycle {
    private let pages: PoolPages
    private let loadBehind: LoadBehind
    private let outOfSight: OutOfSight
    private let restorer: PagePoolRestorer
    private let navigations: () -> Int

    private var state: PagePoolState { pages.state }

    private var awaitingFirstReport = false

    private var backgroundedAt: TimeInterval?

    private var navigationsAtBackground = 0

    private var openedFromOutsideSinceBackground = false

    init(pages: PoolPages, loadBehind: LoadBehind, outOfSight: OutOfSight, navigations: @escaping () -> Int, restorer: PagePoolRestorer) {
        self.navigations = navigations
        self.pages = pages
        self.loadBehind = loadBehind
        self.outOfSight = outOfSight
        self.restorer = restorer
    }

    /// iOS will end the app if it doesn't free memory, so every hidden page goes, even those holding typing.
    func onMemoryWarning() {
        outOfSight.memoryWarned()
        outOfSight.dropSpare()
        let droppable = state.droppable()
        PagePoolEvents.record("memory warning", ("dropping", droppable.count))
        droppable.forEach(pages.drop)
        outOfSight.whenQuiet()
    }

    // Parity deviation: Android keeps the spare while the app is away.
    // iOS ends a backgrounded app that holds on to memory, so the spare goes.
    /// Hidden pages stay, because iOS ends their web views itself if it needs the memory.
    func onEnteredBackground() {
        backgroundedAt = pages.now()
        navigationsAtBackground = navigations()
        openedFromOutsideSinceBackground = false
        loadBehind.stopTimers()
        outOfSight.pause()
    }

    /// After a while away, work out of sight waits behind the check, so it doesn't start as the page on screen refreshes.
    func onWillEnterForeground(checkLater: (@escaping () -> Void) -> Void) {
        loadBehind.resume()
        outOfSight.resume(hold: backAfterAWhileAway() && !openedFromOutsideSinceBackground)
        checkLater { [weak self] in
            self?.checkFreshnessAfterAWhileAway()
            self?.outOfSight.release()
        }
    }

    /// This can arrive just before or just after the app comes back, so it counts either way. What it opens isn't
    /// checked, so work out of sight doesn't wait for the check either.
    func onOpenedFromOutside() {
        openedFromOutsideSinceBackground = true
        outOfSight.release()
    }

    /// Not after a short trip, where a refresh could lose what the person was in the middle of.
    private func checkFreshnessAfterAWhileAway() {
        guard backAfterAWhileAway() else { return }
        guard !openedFromOutsideSinceBackground, navigations() == navigationsAtBackground, state.loadingHostId == nil else { return }
        PagePoolEvents.record("back after a while away", ("page", pages.navigatorName(state.currentHostId)))
        // It may refresh itself now, so nothing starts out of sight until it says it has finished again.
        outOfSight.onPageSettled(state.currentHostId, settled: false)
        pages.navigators.webView(for: state.currentHostId)?.evaluateJavaScript(PageScripts.shown(), completionHandler: nil)
    }

    private func backAfterAWhileAway() -> Bool {
        guard pages.markers.enabled, let backgroundedAt else { return false }
        return pages.now() - backgroundedAt >= PagePoolRules.returnCheckAfter
    }

    func onPageReported() {
        awaitingFirstReport = false
    }

    func restorationActivity() -> NSUserActivity { restorer.activity() }

    /// While the pool is off nothing is saved, except the page left on screen when it switched off this run. After a restore,
    /// pages are saved until a page reports in, so closing again first doesn't lose them.
    func activityToSave() -> NSUserActivity? {
        let leftOnScreen = pages.markers.wasOn && state.currentHostId != state.mainHostId
        return pages.markers.enabled || awaitingFirstReport || leftOnScreen ? restorer.activity() : nil
    }

    /// Rebuilds the page on screen and the back stack saved before iOS closed the app. Call once main has started.
    func restore(from activity: NSUserActivity) {
        if restorer.restore(from: activity) { awaitingFirstReport = true }
    }
}
