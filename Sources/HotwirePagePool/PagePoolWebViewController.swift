import HotwireNative
import UIKit
import WebKit

/// Hotwire's web screen, reporting to the page pool. Apps with their own screen subclass this one instead of
/// HotwireWebViewController.
open class PagePoolWebViewController: HotwireWebViewController {
    override open func visitableDidRender() {
        super.visitableDidRender()
        guard let pool, let name = pool.name(of: self), let webView = visitableView.webView,
              webView === pool.webView(showing: self) else { return }
        pool.onLoaded(name, url: (webView.url ?? currentVisitableURL).absoluteString)
    }

    override open func visitableDidActivateWebView(_ webView: WKWebView) {
        super.visitableDidActivateWebView(webView)
        pool?.prepare(webView, for: self)
    }

    private var pool: PagePool? {
        var ancestor: UIViewController? = self
        while let current = ancestor {
            if let found = current as? PagePoolViewController { return found.pool }
            ancestor = current.parent ?? current.presentingViewController
        }
        return nil
    }
}
