import WebKit

/// Receives the messages one page's web view posts to the pool through
/// page-pool-bridge.js. Only the page's own document counts: any frame inside
/// the page can post here too, and so can a pop-up screen's web view, and
/// neither is the page. So can another site the page was sent to, such as a
/// sign-in provider, so only the app's own sites are heard. Only the page on
/// screen can move what is on screen.
/// Messages arrive a moment after they were sent, so a page that has just left
/// the screen because a page loading behind it came forward is still answered.
final class PagePoolMessageHandler: NSObject, WKScriptMessageHandler {
    static let name = "pagePool"

    private weak var pool: PagePoolControls?
    private let pageName: String
    private let fromPopUp: Bool

    init(pool: PagePoolControls, pageName: String, fromPopUp: Bool = false) {
        self.pool = pool
        self.pageName = pageName
        self.fromPopUp = fromPopUp
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        let fromTheAppsPage = AppPageMessages.fromTheAppsPage(mainFrame: message.frameInfo.isMainFrame, scheme: origin.protocol, host: origin.host, port: origin.port)
        receive(message.body, fromTheAppsPage: fromTheAppsPage)
    }

    func receive(_ body: Any, fromTheAppsPage: Bool) {
        guard !fromPopUp, fromTheAppsPage, let pool, let body = body as? [String: Any],
              let action = body["action"] as? String else { return }
        let url = body["url"] as? String

        switch action {
        case "navigate": url.map { navigate($0, pool: pool) }
        case "back", "cancelLoad": back(pool: pool)
        case "abandonLoad": abandonLoad(pool: pool)
        case "started": pool.onDocumentStarted(pageName)
        case "lookChanged": pool.onLookChanged(pageName)
        case "configure": (body["json"] as? String).map(PagePoolSettings.read)
        case "loaded", "pageInvalidated", "failed": reportAt(action, url: url, pool: pool)
        default: report(action, body: body, pool: pool)
        }
    }

    private func reportAt(_ action: String, url: String?, pool: PagePoolControls) {
        guard let url, isAppUrl(url) else { return }
        switch action {
        case "loaded": pool.onLoaded(pageName, url: url)
        // The page was told yes from the answers it last had, so it is loaded again even if the pool has switched off since.
        case "pageInvalidated": pool.onPageInvalidated(pageName, url: url)
        default: pool.onLoadFailed(pageName, url: url, inPage: true)
        }
    }

    private func report(_ action: String, body: [String: Any], pool: PagePoolControls) {
        switch action {
        case "pageLoaded":
            guard let owner = body["owner"] as? String else { return }
            pool.onPageLoaded(
                pageName,
                owner: owner,
                keep: body["keep"] as? Bool ?? true,
                enabled: body["enabled"] as? Bool ?? false
            )
        case "refreshingInPlace": pool.onRefreshingInPlace(pageName)
        case "refreshEnded": pool.onRefreshEnded(pageName)
        case "typing": pool.onTyping(pageName, typing: body["typing"] as? Bool ?? false)
        case "pageSettled": pool.onPageSettled(pageName, settled: body["settled"] as? Bool ?? false)
        case "dataChanged": pool.onDataChanged(pageName)
        case "reloadPage": reload(pool: pool)
        case "preload": preload(body["paths"] as? String ?? "", pool: pool)
        default: return
        }
    }

    /// Heard with the pool off too, as the site may still have rested the page's live updates.
    private func reload(pool: PagePoolControls) {
        pool.reloadPage(pageName)
    }

    private func preload(_ paths: String, pool: PagePoolControls) {
        guard pool.switchedOn, pool.isCurrent(pageName) else { return }
        pool.onPreloadsListed(pageName, paths: paths)
    }

    private func onScreen(_ pool: PagePoolControls) -> Bool {
        pool.isOnScreenForATap(pageName)
    }

    private func navigate(_ address: String, pool: PagePoolControls) {
        guard pool.switchedOn, isAppUrl(address), let url = URL(string: address) else { return }
        guard onScreen(pool) else {
            PagePoolEvents.fallback("visit dropped, its page left the screen", ("page", pageName), ("url", address))
            return
        }
        pool.navigate(url)
    }

    /// Back, or cancelling a load: the pool decides which when the message arrives, as things stand then.
    private func back(pool: PagePoolControls) {
        guard pool.switchedOn, onScreen(pool) else { return }
        pool.backFrom(pageName)
    }

    /// The user moved on within the page, so a page loading behind is
    /// cancelled. A load that finished meanwhile is left alone, since moving on
    /// within a page isn't a back.
    private func abandonLoad(pool: PagePoolControls) {
        guard pool.switchedOn, pool.isCurrent(pageName), pool.hasPendingLoad else { return }
        pool.cancelLoad()
    }
}
