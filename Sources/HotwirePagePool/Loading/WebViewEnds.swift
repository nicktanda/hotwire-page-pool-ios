import WebKit

/// When iOS ends a web view's content process, a hidden page goes without telling Hotwire, which would load it again unseen.
/// Hotwire reloads the address the screen was opened for, which in a reused web view is an older page, so the page is
/// sent back to where it was once it lands.
final class WebViewEnds {
    private let pages: PoolPages
    private let outOfSight: OutOfSight
    private let guarded: Guarded

    private var state: PagePoolState { pages.state }

    init(pages: PoolPages, outOfSight: OutOfSight, guarded: @escaping Guarded) {
        self.pages = pages
        self.outOfSight = outOfSight
        self.guarded = guarded
    }

    // MARK: - What iOS and Hotwire report

    /// Returns whether the page goes, so Hotwire isn't told.
    func processEnded(_ hostId: Int) -> Bool {
        guard goesWhenItsWebViewEnds(hostId) else {
            loadedAgain(hostId)
            return false
        }
        let wasAt = state.urlOf(hostId)
        // Not while WebKit is still telling its web view what happened.
        DispatchQueue.main.async(execute: guarded { [weak self] in self?.letGo(hostId, loadAgainIfKept: true, wasAt: wasAt) })
        return true
    }

    func note(_ webView: WKWebView, of hostId: Int) {
        guard pages.recovery.note(webView, of: hostId, at: returnAddress(of: hostId)), goesWhenItsWebViewEnds(hostId) else { return }
        DispatchQueue.main.async(execute: guarded { [weak self] in self?.letGo(hostId) })
    }

    /// With `loadAgainIfKept`, a page that came on screen meanwhile is loaded
    /// again, since Hotwire wasn't told its web view ended.
    /// `wasAt` is where the page was when its web view ended; a tap that has since taken the web view for another page loads that page itself.
    func letGo(_ hostId: Int, loadAgainIfKept: Bool = false, wasAt: String? = nil) {
        guard goesWhenItsWebViewEnds(hostId) else {
            let takenForAnother = hostId == state.loadingHostId && wasAt != nil && !samePage(state.loadingURL, wasAt)
            if loadAgainIfKept, !takenForAnother, let navigator = pages.navigator(for: hostId) {
                loadedAgain(hostId)
                navigator.session.reload()
            }
            return
        }
        let reason = "hidden page's web view ended"
        if state.isUnseen(hostId) { return outOfSight.memoryTookBack(hostId, reason: reason) }
        PagePoolEvents.fallback(reason, ("page", pages.navigatorName(hostId)))
        if hostId == state.warmHostId {
            outOfSight.dropSpare()
        } else {
            pages.drop(hostId)
        }
        outOfSight.whenQuiet()
    }

    // MARK: - Sending the page back where it was

    func takeReturn(of hostId: Int, landedAt url: String) -> String? {
        guard let address = pages.recovery.takeAddress(of: hostId), !samePage(url, address) else { return nil }
        return address
    }

    func forgetReturn(of hostId: Int) {
        _ = pages.recovery.takeAddress(of: hostId)
    }

    // MARK: - Private

    private func goesWhenItsWebViewEnds(_ hostId: Int) -> Bool {
        state.isOutOfSight(hostId) && (state.isLive(hostId) || hostId == state.warmHostId)
    }

    /// Hotwire loads the page again, and it's sent back to where it was once it lands.
    private func loadedAgain(_ hostId: Int) {
        PagePoolEvents.record("web view ended, loaded again", ("page", pages.navigatorName(hostId)))
        returnAddress(of: hostId).map { pages.recovery.returnTo($0, of: hostId) }
    }

    private func returnAddress(of hostId: Int) -> String? {
        hostId == state.loadingHostId ? state.loadingURL : state.urlOf(hostId)
    }
}
