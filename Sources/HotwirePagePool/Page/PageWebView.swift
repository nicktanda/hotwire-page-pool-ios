import WebKit

/// Tells the pool when iOS ends the content process, before Hotwire reloads the
/// page. Hotwire sets itself as navigation delegate again with each page load,
/// so the web view wraps whatever it sets in a relay.
class PageWebView: WKWebView {
    /// Returns true when the pool lets the page go, so Hotwire doesn't load it again out of sight.
    var contentProcessEnded: () -> Bool = { false }

    private(set) var relay: NavigationRelay?

    override var navigationDelegate: (any WKNavigationDelegate)? {
        get { relay?.target }
        set {
            relay = newValue.map { NavigationRelay(target: $0, webView: self) }
            super.navigationDelegate = relay
        }
    }
}

/// Each call is passed on by hand, as WebKit asks once which calls the delegate answers and a forwarded call would
/// crash once Hotwire's weakly held delegate had gone. These are every call Hotwire 1.2.2's session and first load answer.
final class NavigationRelay: NSObject, WKNavigationDelegate {
    private(set) weak var target: (any WKNavigationDelegate)?
    private weak var webView: PageWebView?

    init(target: any WKNavigationDelegate, webView: PageWebView) {
        self.target = target
        self.webView = webView
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if target?.webView?(webView, decidePolicyFor: navigationAction, decisionHandler: decisionHandler) == nil {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if target?.webView?(webView, decidePolicyFor: navigationResponse, decisionHandler: decisionHandler) == nil {
            // What WebKit does with no delegate: show what it can, and nothing else.
            decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        target?.webView?(webView, didStartProvisionalNavigation: navigation)
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        target?.webView?(webView, didReceiveServerRedirectForProvisionalNavigation: navigation)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        target?.webView?(webView, didFailProvisionalNavigation: navigation, withError: error)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        target?.webView?(webView, didCommit: navigation)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        target?.webView?(webView, didFinish: navigation)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        target?.webView?(webView, didFail: navigation, withError: error)
    }

    func webView(
        _ webView: WKWebView,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if target?.webView?(webView, didReceive: challenge, completionHandler: completionHandler) == nil {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if self.webView?.contentProcessEnded() == true { return }
        target?.webViewWebContentProcessDidTerminate?(webView)
    }
}
