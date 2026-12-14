import HotwireNative
import UIKit
import WebKit

/// Adds the pool's scripts and message handler to a page's web view.
enum PageWebViewSetup {
    /// The scripts every page gets, in this order. The bridge comes first, since
    /// the pool's scripts need the `window.PagePool` it defines; page-pool-visits.js
    /// needs Hotwire's adapter, which only exists once the document has loaded.
    static let scripts: [(name: String, injectionTime: WKUserScriptInjectionTime)] = [
        ("page-pool-bridge", .atDocumentStart),
        ("page-pool", .atDocumentStart),
        ("page-pool-navigation", .atDocumentStart),
        ("page-pool-visits", .atDocumentEnd)
    ]

    static func install(on webView: WKWebView, navigator: Navigator, pool: PagePool, pageName: String, fromPopUp: Bool) {
        install(into: webView.configuration.userContentController, navigator: navigator, pool: pool, pageName: pageName, fromPopUp: fromPopUp)
        pool.setUpPage?(webView, pageName)
    }

    static func install(into controller: MessageHandlerRegistry, navigator: Navigator, pool: PagePool, pageName: String, fromPopUp: Bool) {
        controller.add(PagePoolMessageHandler(pool: pool, pageName: pageName, fromPopUp: fromPopUp), name: PagePoolMessageHandler.name)
        controller.addUserScript(WKUserScript(source: PageScripts.appOrigin, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        for script in scripts {
            guard let source = source(of: script.name) else { continue }
            controller.addUserScript(WKUserScript(source: source, injectionTime: script.injectionTime, forMainFrameOnly: true))
        }
    }

    static func source(of name: String) -> String? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "js", subdirectory: "Resources") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
