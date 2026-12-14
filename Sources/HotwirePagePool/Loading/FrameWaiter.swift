import WebKit

protocol FrameWaiter {
    func whenReady(_ webView: WKWebView, _ ready: @escaping () -> Void)
}

// Parity deviation: Android asks the WebView itself
// (postVisualStateCallback). WKWebView has no such call, and asking the page
// for its next animation frame needs a WebKit library the iOS 18.4 simulator
// doesn't have, so a snapshot stands in.
/// Waits until a web view has drawn its page. A page reports itself loaded
/// before its web view has drawn it, so if it came forward then, it would show
/// empty, or show the page the web view held before. A snapshot only completes
/// once the web view has drawn, so a 1-pixel one tells when it's ready.
///
/// Hotwire hides a web view behind its own blank screen while it loads the
/// page's screen, and only shows it a couple of frames after the page reports
/// itself loaded. So the snapshot is only taken once the web view is showing,
/// and the page comes forward after `PagePoolRules.frameFallback` drawn or not.
struct DrawnFrames: FrameWaiter {
    private static let frame: TimeInterval = 1.0 / 60

    func whenReady(_ webView: WKWebView, _ ready: @escaping () -> Void) {
        var done = false
        let once = {
            guard !done else { return }
            done = true
            ready()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + PagePoolRules.frameFallback, execute: once)
        let snapshot: () -> Void = { [weak webView] in
            guard let webView else { return once() }
            let point = WKSnapshotConfiguration()
            point.rect = CGRect(x: 0, y: 0, width: 1, height: 1)
            point.snapshotWidth = 1
            webView.takeSnapshot(with: point) { _, _ in once() }
        }
        whenShowing(webView, isDone: { done }, then: snapshot)
    }

    private func whenShowing(_ webView: WKWebView, isDone: @escaping () -> Bool, then: @escaping () -> Void) {
        guard !isDone() else { return }
        guard webView.isHidden else { return then() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.frame) { [weak webView] in
            guard let webView else { return then() }
            whenShowing(webView, isDone: isDone, then: then)
        }
    }
}

/// Doesn't wait at all. For tests, whose web views never draw.
struct ImmediateFrames: FrameWaiter {
    func whenReady(_ webView: WKWebView, _ ready: @escaping () -> Void) { ready() }
}
