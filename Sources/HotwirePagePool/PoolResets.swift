import HotwireNative
import Foundation

// Parity deviation: Android has MainRestarts and StartedWork, which
// hold Hotwire's navigation until its activity has started again. iOS has no
// such lifecycle, so main is restarted straight away.
/// The ways the pool starts over. All of them let pages go through `letGo`,
/// so none forgets something the others clear.
final class PoolResets {
    private let pages: PoolPages
    private let loadBehind: LoadBehind
    private let navigation: PoolNavigation

    private var state: PagePoolState { pages.state }

    init(pages: PoolPages, loadBehind: LoadBehind, navigation: PoolNavigation) {
        self.pages = pages
        self.loadBehind = loadBehind
        self.navigation = navigation
    }

    enum Keeping {
        case pageOnScreen
        case mainOnly
    }

    func letGo(_ keeping: Keeping, restartMainAt url: URL? = nil) {
        pages.preloads.forgetSession()
        navigation.forgetTaps()
        loadBehind.finish()
        switch keeping {
        case .pageOnScreen:
            // Main out of sight still shows what it showed, even when its address has been forgotten.
            let mainOutOfSight = state.currentHostId != state.mainHostId
            state.onSessionChanged().forEach(pages.removePage)
            if let url, mainOutOfSight {
                // Main may still cover the page on screen, and would show Hotwire's blank screen over it as it loads.
                pages.containers?.uncover()
                pages.forgetPage(state.mainHostId)
                pages.host?.pageDropped(source: pages.navigatorName(state.mainHostId))
                pages.navigators.main.route(url, options: VisitOptions(action: .replace))
            }
        case .mainOnly:
            pages.markers.forgetSession()
            pages.forgetPage(state.mainHostId)
            pages.navigators.openHostIds.forEach(pages.removePage)
            state.reset()
            pages.host?.pagesReset()
            if let url { pages.navigators.main.route(url, options: VisitOptions(action: .replace)) }
        }
        pages.arrange()
    }

    /// Main out of sight shows the old look, so its page loads again from scratch where it was, unless it holds typing.
    /// A visit within the old page would keep its old look, as Turbo doesn't run the page's head scripts again.
    func restartMainForNewLook() {
        let mainHostId = state.mainHostId
        guard !state.isInUse(mainHostId), !pages.unsent.has(mainHostId), state.urlOf(mainHostId) != nil else { return }
        // Main may still cover the page on screen, and would show Hotwire's blank screen over it as it loads.
        pages.containers?.uncover()
        state.forget(mainHostId)
        pages.forgetPage(mainHostId)
        pages.host?.pageDropped(source: pages.navigatorName(mainHostId))
        pages.navigators.main.session.reload()
    }

    func switchOff() {
        PagePoolEvents.record("switched off", ("current", pages.navigatorName(state.currentHostId)))
        pages.markers.switchOff()
        letGo(.pageOnScreen)
    }

    /// The pool's records disagreeing is a bug, so it switches itself off until the app starts afresh.
    func afterFault() {
        PagePoolEvents.record("switched off after a fault", ("current", pages.navigatorName(state.currentHostId)))
        pages.markers.switchOffForThisRun()
        pages.host?.hideLoading()
        // Keeping the page on screen would trust the very record that failed, so main starts again at its address.
        guard state.isLive(state.currentHostId), state.currentHostId != state.warmHostId else {
            return letGo(.mainOnly, restartMainAt: pages.navigators.address(of: state.currentHostId))
        }
        letGo(.pageOnScreen)
    }

    /// The address carries the user's token, so it is never recorded.
    func signIn(at url: URL) {
        PagePoolEvents.record("main restarted", ("url", "sign-in"))
        letGo(.mainOnly, restartMainAt: url)
    }
}
