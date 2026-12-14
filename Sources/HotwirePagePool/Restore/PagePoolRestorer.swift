import Foundation

/// Brings the pool back after iOS closed the app in the background. Only the
/// page on screen, main's page and the back stack are kept, so a restore
/// doesn't load every web view at once.
final class PagePoolRestorer {
    private let state: PagePoolState
    private let now: () -> TimeInterval
    private let restartMain: (URL) -> Void
    private let open: (Int, URL) -> Void
    private let show: (Int) -> Void

    init(
        state: PagePoolState,
        now: @escaping () -> TimeInterval,
        restartMain: @escaping (URL) -> Void,
        open: @escaping (Int, URL) -> Void,
        show: @escaping (Int) -> Void
    ) {
        self.state = state
        self.now = now
        self.restartMain = restartMain
        self.open = open
        self.show = show
    }

    func activity() -> NSUserActivity {
        PagePoolSavedState(
            currentHostId: state.currentHostId,
            currentURL: state.urlOf(state.currentHostId),
            mainURL: state.urlOf(state.mainHostId),
            stack: state.settledStackEntries,
            currentOpening: opening(of: state.currentHostId),
            mainOpening: opening(of: state.mainHostId)
        ).activity()
    }

    /// Rebuilds the saved page on screen and back stack. Hotwire starts main at
    /// the page it was created for, so main is also sent back to the page it was
    /// on. Call once main has started.
    @discardableResult
    func restore(from activity: NSUserActivity) -> Bool {
        guard let saved = PagePoolSavedState(from: activity, mainHostId: state.mainHostId) else { return false }

        if let mainURL = saved.mainURL, !isSignInAddress(mainURL), !samePage(mainURL, PagePoolSettings.startURL?.absoluteString),
           let url = URL(string: mainURL) {
            restartMain(url)
        }

        guard saved.currentHostId != state.mainHostId, let currentURL = saved.currentURL, let url = URL(string: currentURL) else {
            state.restore(livePages: [], entries: saved.stack, currentHostId: state.mainHostId)
            restoreOpening(of: state.mainHostId, from: saved.mainOpening)
            return true
        }
        let live = LivePage(hostId: saved.currentHostId, url: currentURL, lastShownAt: now())
        state.restore(livePages: [live], entries: saved.stack, currentHostId: saved.currentHostId)
        restoreOpening(of: state.mainHostId, from: saved.mainOpening)
        restoreOpening(of: saved.currentHostId, from: saved.currentOpening)
        open(saved.currentHostId, url)
        show(saved.currentHostId)
        return true
    }

    private func opening(of hostId: Int) -> Opening? {
        state.pageIn(hostId).map { Opening(openedFor: $0.openedFor, landedOn: $0.landedOn, openedOn: $0.openedOn) }
    }

    private func restoreOpening(of hostId: Int, from opening: Opening?) {
        guard let opening else { return }
        state.restoreOpening(hostId, openedFor: opening.openedFor, landedOn: opening.landedOn, openedOn: opening.openedOn)
    }
}
