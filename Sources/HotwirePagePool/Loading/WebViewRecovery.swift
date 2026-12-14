import WebKit

/// Puts a page back where it was after iOS ends its web view's process. Hotwire
/// rebuilds the web view at the address its navigator was created for, so the
/// pool sends it back to the page it was on once it has loaded.
final class WebViewRecovery {
    /// Held weakly: the navigator holds it until Hotwire replaces it, so one that has gone was replaced.
    private struct Noted {
        weak var webView: WKWebView?
    }

    private var webViews: [Int: Noted] = [:]
    private var addresses: [Int: String] = [:]

    /// Records `webView` as the one `hostId` uses. A different web view from
    /// before, or the one before having gone, means Hotwire rebuilt it, so the
    /// page will be sent back to `address`.
    @discardableResult
    func note(_ webView: WKWebView, of hostId: Int, at address: String?) -> Bool {
        let rebuilt = webViews[hostId].map { $0.webView !== webView } ?? false
        if rebuilt, let address { addresses[hostId] = address }
        webViews[hostId] = Noted(webView: webView)
        return rebuilt
    }

    func returnTo(_ address: String, of hostId: Int) {
        addresses[hostId] = address
    }

    func takeAddress(of hostId: Int) -> String? {
        addresses.removeValue(forKey: hostId)
    }

    func forget(_ hostId: Int) {
        webViews.removeValue(forKey: hostId)
        addresses.removeValue(forKey: hostId)
    }
}
