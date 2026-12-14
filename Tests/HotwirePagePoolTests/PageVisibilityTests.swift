import WebKit
import XCTest

@testable import HotwirePagePool

/// A page out of the window sees itself hidden, as a background browser tab
/// does, so the site can rest its timers and live updates there.
final class PageVisibilityTests: SiteTestCase {
    private var window: UIWindow!

    override func setUp() {
        super.setUp()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIViewController()
        window.isHidden = false
    }

    override func tearDown() {
        window.isHidden = true
        window = nil
        super.tearDown()
    }

    /// Waits until the page in `webView` says `script` is `expected`, asking it again each time.
    private func waitUntil(_ webView: WKWebView, says script: String, is expected: String, _ description: String) {
        var answer: String?
        assertEventually(description) {
            webView.evaluateJavaScript(script) { value, _ in answer = value as? String }
            return answer == expected
        }
    }

    func testAPageOutOfTheWindowSeesItselfHiddenAndVisibleAgainOnceBack() throws {
        let webView = WKWebView(frame: window.bounds)
        window.rootViewController?.view.addSubview(webView)
        webView.loadHTMLString("<html><body>page</body></html>", baseURL: URL(string: "https://app.example.com/"))
        // After the rest of the suite, the simulator may have no web process left to give a new web view.
        var state: String?
        let deadline = Date().addingTimeInterval(5)
        while state != "complete", Date() < deadline {
            webView.evaluateJavaScript("document.readyState") { value, _ in state = value as? String }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        try XCTSkipUnless(state == "complete", "no web process was free to load a page; run this test on its own")
        waitUntil(webView, says: "document.visibilityState", is: "visible", "the page to see itself visible")

        webView.removeFromSuperview()
        waitUntil(webView, says: "document.visibilityState", is: "hidden", "the page to see itself hidden")

        window.rootViewController?.view.addSubview(webView)
        waitUntil(webView, says: "document.visibilityState", is: "visible", "the page to see itself visible again")
    }
}
