import Foundation

final class PoolSessions {
    private let pages: PoolPages
    private let resets: PoolResets
    private let show: (Int) -> Void

    private var state: PagePoolState { pages.state }

    init(pages: PoolPages, resets: PoolResets, show: @escaping (Int) -> Void) {
        self.pages = pages
        self.resets = resets
        self.show = show
    }

    func onSessionChanged(from name: String?) {
        guard takesSessionChange(from: name) else { return }
        pages.markers.forgetSession()
        dropOtherSessions(from: name)
    }

    /// The page loading behind may change the session too, and then comes forward.
    func takesSessionChange(from name: String?) -> Bool {
        guard let caller = name.flatMap(pages.hostId(named:)), caller != state.currentHostId else { return true }
        guard state.isInUse(caller) else { return false }
        show(caller)
        return true
    }

    func dropOtherSessions(from name: String?) {
        PagePoolEvents.record("session changed", ("from", name))
        resets.letGo(.pageOnScreen, restartMainAt: PagePoolSettings.startURL)
    }
}
