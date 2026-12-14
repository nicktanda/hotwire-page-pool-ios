import HotwireNative
import UIKit
import WebKit

/// Holds each live page's navigator: main's, which the scene launched into, and the others the pool opens.
final class PageNavigators {
    static let mainNavigatorName = "main"
    static let mainHostId = 0
    static let pageHostIds = Array(1...7)
    private static let navigatorPrefix = "page-"

    let main: Navigator
    private(set) var others: [Int: Navigator] = [:]

    weak var delegate: (NavigatorDelegate & WKUIDelegate)?

    var guarded: Guarded = { $0 }

    init(main: Navigator) {
        self.main = main
    }

    var all: [(hostId: Int, navigator: Navigator)] {
        [(Self.mainHostId, main)] + others.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    var openHostIds: [Int] { others.keys.sorted() }

    func navigatorName(_ hostId: Int) -> String {
        hostId == Self.mainHostId ? Self.mainNavigatorName : Self.navigatorPrefix + String(hostId - 1)
    }

    func hostId(named name: String) -> Int? {
        ([Self.mainHostId] + Self.pageHostIds).first { navigatorName($0) == name }
    }

    func navigator(for hostId: Int) -> Navigator? {
        hostId == Self.mainHostId ? main : others[hostId]
    }

    func webView(for hostId: Int) -> WKWebView? { navigator(for: hostId)?.session.webView }

    /// The name of the page whose navigator shows `viewController`, including in its modal stack.
    func name(of viewController: UIViewController) -> String? {
        let navigationController = viewController as? UINavigationController ?? viewController.navigationController
        return all.first {
            $0.navigator.rootViewController === navigationController
                || $0.navigator.modalRootViewController === navigationController
        }.map { navigatorName($0.hostId) }
    }

    func name(of webView: WKWebView) -> String? {
        all.first {
            $0.navigator.session.webView === webView || $0.navigator.modalSession.webView === webView
        }.map { navigatorName($0.hostId) }
    }

    /// Creates the navigator for a new page at `url`. It isn't started yet, so the caller can put it on screen first.
    func open(_ hostId: Int, at url: URL) -> Navigator {
        let navigator = Navigator(configuration: .init(name: navigatorName(hostId), startLocation: url))
        if let delegate {
            navigator.delegate = delegate
            navigator.webkitUIDelegate = delegate
        }
        others[hostId] = navigator
        return navigator
    }

    func close(_ hostId: Int) -> Navigator? {
        others.removeValue(forKey: hostId)
    }

    func evaluateOnEveryPage(_ scriptFor: (Int) -> String) {
        for (hostId, navigator) in all {
            navigator.session.webView.evaluateJavaScript(scriptFor(hostId), completionHandler: nil)
        }
    }

    /// Visits `url` in `hostId`'s web view with the page's own Turbo, as a
    /// replace so the web view's history never grows as the pool reuses it. A
    /// page without Turbo ready, such as an error page, or one asked to go
    /// `natively`, is routed by Hotwire instead. `started` runs once the visit
    /// has begun.
    /// `routingNatively` is called just before Hotwire is asked for the page,
    /// which gives the page a new screen.
    func visit(
        _ hostId: Int,
        _ url: URL,
        natively: Bool,
        outOfSight: Bool = false,
        routingNatively: @escaping () -> Void = {},
        cantVisitAhead: (() -> Void)? = nil,
        started: @escaping () -> Void
    ) {
        guard let navigator = navigator(for: hostId) else { return }
        if natively {
            routingNatively()
            navigator.route(url, options: VisitOptions(action: .replace))
            return started()
        }
        navigator.session.webView.evaluateJavaScript(PageScripts.visitInPlace(url.absoluteString, outOfSight: outOfSight, ahead: cantVisitAhead != nil)) { [weak self, weak navigator] visited, _ in
            self?.guarded { [weak self, weak navigator] in
                // The page may have gone, or another taken its place, while the page answered.
                guard let self, let navigator, self.navigator(for: hostId) === navigator else { return }
                if visited as? Bool != true {
                    // A load out of sight from scratch couldn't say it was loaded ahead, so the page goes instead.
                    if let cantVisitAhead { return cantVisitAhead() }
                    routingNatively()
                    navigator.route(url, options: VisitOptions(action: .replace))
                }
                started()
            }()
        }
    }

    /// Where the page in `hostId` is, or where its screen was opened for a page that hasn't reported an address yet.
    func address(of hostId: Int) -> URL? {
        guard let navigator = navigator(for: hostId) else { return nil }
        return navigator.session.webView.url ?? navigator.session.topmostVisitable?.initialVisitableURL
    }

    /// Asks Hotwire to visit `url` in `hostId`, replacing what it shows. With
    /// `reset`, the page loads from scratch, for a web view that has stopped answering.
    /// `started` runs once the reset visit has begun, so the old page's late reports are told apart until then.
    func routeReplace(_ hostId: Int, _ url: URL, reset: Bool = false, started: @escaping () -> Void = {}) {
        guard let navigator = navigator(for: hostId) else { return }
        navigator.route(url, options: VisitOptions(action: .replace))
        guard reset else { return started() }
        reloadOnceShown(navigator, url, passesLeft: 5, started: started)
    }

    /// Asked of the new screen, as Hotwire only counts it as the page's once it appears, and would otherwise reload the old one.
    private func reloadOnceShown(_ navigator: Navigator, _ url: URL, passesLeft: Int, started: @escaping () -> Void) {
        DispatchQueue.main.async(execute: guarded { [weak self, weak navigator] in
            guard let self, let navigator else { return started() }
            if let screen = navigator.rootViewController.topViewController as? Visitable,
               samePage(screen.initialVisitableURL.absoluteString, url.absoluteString) {
                navigator.session.visit(screen, options: VisitOptions(action: .replace), reload: true)
                return started()
            }
            if passesLeft > 1 { return self.reloadOnceShown(navigator, url, passesLeft: passesLeft - 1, started: started) }
            // A page whose scripts changed isn't visited within the same old page, which would only ask to reload again.
            if let current = navigator.session.topmostVisitable?.initialVisitableURL, samePage(current.absoluteString, url.absoluteString) {
                navigator.session.reload()
                return started()
            }
            PagePoolEvents.fallback("new screen to reload not found", ("url", url.absoluteString))
            started()
        })
    }

    /// Loads the page in `hostId` again with a full load, keeping a screenshot of it on screen until the new one draws.
    func reloadFromScratch(_ hostId: Int) {
        guard let navigator = navigator(for: hostId) else { return }
        if let view = navigator.session.topmostVisitable?.visitableView {
            view.updateScreenshot()
            view.showScreenshot()
        }
        navigator.session.reload()
    }
}
