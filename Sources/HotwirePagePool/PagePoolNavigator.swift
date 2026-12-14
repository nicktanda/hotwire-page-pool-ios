import HotwireNative
import UIKit
import WebKit

/// A Hotwire Native navigator with the page pool. Create one in place of a Navigator, put its `rootViewController`
/// in the window and call `start()`; the site's page-pool-config does the rest.
@MainActor
public final class PagePoolNavigator: NSObject {
    public let rootURL: URL
    public let rootViewController: PagePoolViewController

    /// Hears every navigator's proposals and failures after the pool, as a Navigator's delegate would.
    public weak var delegate: NavigatorDelegate?

    /// Adds an app's own message handlers or scripts to each page's web view as it is set up.
    public var setUpPage: ((WKWebView, String) -> Void)? {
        get { pool.setUpPage }
        set { pool.setUpPage = newValue }
    }

    /// Opens an address outside the app. Tests replace this.
    public var openOutside: (URL) -> Void = { UIApplication.shared.open($0) }

    let main: Navigator
    let pool: PagePool

    public init(rootURL: URL) {
        self.rootURL = rootURL
        PagePoolSettings.trustOrigin(of: rootURL)
        Self.configureHotwire()
        main = Navigator(configuration: .init(name: PagePool.mainNavigatorName, startLocation: rootURL))
        pool = PagePool(main: main)
        rootViewController = PagePoolViewController()
        super.init()
        main.delegate = self
        main.webkitUIDelegate = self
        pool.navigatorDelegate = self
        registerRouteDecisionHandlers([
            AppNavigationRouteDecisionHandler(),
            SafariViewControllerRouteDecisionHandler(),
            SystemNavigationRouteDecisionHandler()
        ])
        rootViewController.attach(main: main, pool: pool)
        pool.host = rootViewController
        pool.place(in: rootViewController.pageContainers)
        pool.observeSystem()
    }

    /// Registers the app's own route decision handlers behind the pool's check, which stops a page out of sight
    /// leaving the app. Use this instead of `Hotwire.registerRouteDecisionHandlers`, which would replace the check.
    public func registerRouteDecisionHandlers(_ handlers: [any RouteDecisionHandler]) {
        Hotwire.registerRouteDecisionHandlers([PagePoolLeaveCheck(pool: pool)] + handlers)
    }

    public func start() {
        pool.prepare(main.session.webView, for: main.rootViewController)
        main.start()
    }

    /// The navigator of the page on screen, for anything an app routes itself.
    public var currentNavigator: Navigator { pool.currentNavigator }

    /// Opens `url` from outside the app, such as a notification or universal link, so back returns to the page the
    /// person was on. Another origin goes through Hotwire, as any proposal would.
    public func route(_ url: URL) {
        pool.onOpenedFromOutside()
        if pool.switchedOn, isAppUrl(url.absoluteString) {
            pool.navigateFresh(url)
        } else {
            pool.currentNavigator.route(url)
        }
    }

    public func stateRestorationActivity() -> NSUserActivity? {
        pool.activityToSave()
    }

    public func restore(from activity: NSUserActivity) {
        pool.restore(from: activity)
    }

    /// The token the site looks for, after whatever the app set, and the pool's web view and screen.
    static func configureHotwire() {
        let prefix = (Hotwire.config.applicationUserAgentPrefix ?? "").trimmingCharacters(in: .whitespaces)
        if !prefix.contains(PagePoolRules.userAgentToken) {
            Hotwire.config.applicationUserAgentPrefix = [prefix, PagePoolRules.userAgentToken].filter { !$0.isEmpty }.joined(separator: " ")
        }
        let makeWebView = Hotwire.config.makeCustomWebView
        Hotwire.config.makeCustomWebView = { configuration in
            let made = makeWebView(configuration)
            if made is PageWebView { return made }
            return PageWebView(frame: .zero, configuration: configuration)
        }
        Hotwire.config.defaultViewController = { url in PagePoolWebViewController(url: url) }
    }
}

extension PagePoolNavigator: @preconcurrency NavigatorDelegate {
    public func handle(proposal: VisitProposal, from navigator: Navigator) -> ProposalResult {
        let scheme = proposal.url.scheme ?? ""
        guard ["http", "https"].contains(scheme), isAppUrl(proposal.url.absoluteString) else {
            if pool.mayLeaveTheApp(from: navigator) { openOutside(proposal.url) }
            return .reject
        }
        return delegate?.handle(proposal: proposal, from: navigator) ?? .accept
    }

    public func visitableDidFailRequest(_ visitable: any Visitable, error: any Error, retryHandler: RetryBlock?) {
        let pageName = pool.name(of: visitable.visitableViewController)
        if let pageName, pool.takeFailedRefresh(pageName) { return }

        let webView = pool.webView(showing: visitable.visitableViewController) ?? main.session.webView
        if let currentHost = webView.url?.host, let visitableHost = visitable.currentVisitableURL.host, currentHost != visitableHost {
            retryHandler?()
            return
        }

        if let pageName {
            pool.onLoadFailed(pageName, url: visitable.currentVisitableURL.absoluteString)
            guard pool.isHeld(pageName) else { return }
            pool.onErrorShown(pageName)
        }

        if let delegate {
            delegate.visitableDidFailRequest(visitable, error: error, retryHandler: retryHandler)
        } else if let errorPresenter = visitable as? ErrorPresenter {
            errorPresenter.presentError(error) { retryHandler?() }
        }
    }
}

extension PagePoolNavigator: WKUIDelegate {
    public func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let answer = PageDialogs.once { (_: Void) in completionHandler() }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in answer(()) })
        if !showDialog(alert, from: webView) { answer(()) }
    }

    public func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let answer = PageDialogs.once(completionHandler)
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in answer(true) })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer(false) })
        if !showDialog(alert, from: webView) { answer(false) }
    }

    public func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                        defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                        completionHandler: @escaping (String?) -> Void) {
        let answer = PageDialogs.once(completionHandler)
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in answer(alert.textFields?.first?.text ?? defaultText) })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer(nil) })
        if !showDialog(alert, from: webView) { answer(nil) }
    }

    public func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                        initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                        decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(mediaCaptureDecision(for: webView))
    }

    /// Only the page in use gets the camera or microphone, so a page out of sight can't record.
    func mediaCaptureDecision(for webView: WKWebView) -> WKPermissionDecision {
        guard pool.switchedOn else { return .prompt }
        let inUse = pool.navigators.name(of: webView).map(pool.isInUse) ?? false
        return inUse ? .prompt : .deny
    }

    /// A page loading behind, or kept out of sight, gets no dialog over another page, so it is answered straight away.
    private func showDialog(_ alert: UIAlertController, from webView: WKWebView) -> Bool {
        let onScreen = !pool.switchedOn || (pool.navigators.name(of: webView).map(pool.isCurrent) ?? false)
        return PageDialogs.present(alert, over: rootViewController.view.window?.rootViewController ?? rootViewController, onScreen: onScreen)
    }
}

/// Shows the dialogs pages ask for. WebKit ends the app if a dialog is never
/// answered, or answered twice, so a dialog that can't be shown is answered at once.
enum PageDialogs {
    static func present(_ alertController: UIAlertController, over root: UIViewController?, onScreen: Bool) -> Bool {
        guard onScreen, var top = root else { return false }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        guard !(top is UIAlertController) else { return false }
        top.present(alertController, animated: true)
        return alertController.presentingViewController != nil
    }

    static func once<Answer>(_ completionHandler: @escaping (Answer) -> Void) -> (Answer) -> Void {
        var answered = false
        return { answer in
            guard !answered else { return }
            answered = true
            completionHandler(answer)
        }
    }
}
