import HotwireNative
import WebKit

// MARK: - Setting up each page's web view, and the ways in for one ending

extension PagePool {
    func setUp(_ webView: WKWebView, navigator: Navigator, hostId: Int, fromPopUp: Bool) {
        let name = navigatorName(hostId)
        PageWebViewSetup.install(on: webView, navigator: navigator, pool: self, pageName: name, fromPopUp: fromPopUp)
        guard !fromPopUp else { return }
        (webView as? PageWebView)?.contentProcessEnded = { [weak self] in self?.onContentProcessEnded(name) ?? false }
        webViewEnds.note(webView, of: hostId)
    }

    /// Returns whether the page goes, so Hotwire doesn't load it again out of sight.
    func onContentProcessEnded(_ name: String) -> Bool {
        guardian.run {
            guard let hostId = hostId(named: name) else {
                PagePoolEvents.record("web view ended, loaded again", ("page", name))
                return false
            }
            return webViewEnds.processEnded(hostId)
        }
    }

}
