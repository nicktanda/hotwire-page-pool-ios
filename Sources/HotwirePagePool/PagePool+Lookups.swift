import HotwireNative
import UIKit
import WebKit

extension PagePool {
    var main: Navigator { navigators.main }

    var navigatorDelegate: (NavigatorDelegate & WKUIDelegate)? {
        get { navigators.delegate }
        set { navigators.delegate = newValue }
    }

    var loadTimeout: TimeInterval {
        get { loadBehind.timeout }
        set { loadBehind.timeout = newValue }
    }

    var frames: FrameWaiter {
        get { loadBehind.frames }
        set { loadBehind.frames = newValue }
    }

    var currentNavigator: Navigator { navigators.navigator(for: state.currentHostId) ?? main }

    func navigatorName(_ hostId: Int) -> String { navigators.navigatorName(hostId) }

    func hostId(named name: String) -> Int? { navigators.hostId(named: name) }

    func navigator(for hostId: Int) -> Navigator? { navigators.navigator(for: hostId) }

    func name(of viewController: UIViewController) -> String? { navigators.name(of: viewController) }

    func webView(showing viewController: UIViewController) -> WKWebView? {
        name(of: viewController).flatMap(hostId(named:)).flatMap(navigators.webView(for:))
    }

    func isCurrent(_ name: String) -> Bool { hostId(named: name) == state.currentHostId }

    /// A page out of sight can't open Safari over the page on screen, as when its session expires and its sign-in goes
    /// to another site. A page that has just made way for a tap still counts, as the tap reaches the app late.
    func mayLeaveTheApp(from navigator: Navigator) -> Bool {
        name(of: navigator.rootViewController).map(isOnScreenForATap) ?? true
    }

    func isInUse(_ name: String) -> Bool {
        hostId(named: name).map(state.isInUse) ?? false
    }

    func isHeld(_ name: String) -> Bool {
        guard let hostId = hostId(named: name) else { return true }
        return state.isLive(hostId) && navigator(for: hostId) != nil
    }

    /// Whether Hotwire has finished showing `viewController` as its page's current screen, which it does only once the page has appeared.
    func hasFinishedShowing(_ viewController: UIViewController) -> Bool {
        guard let name = name(of: viewController), let hostId = hostId(named: name),
              let navigator = navigator(for: hostId) else { return true }
        return navigator.session.topmostVisitable?.visitableViewController === viewController
    }
}
