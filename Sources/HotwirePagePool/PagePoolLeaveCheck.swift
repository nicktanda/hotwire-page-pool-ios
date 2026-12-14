import HotwireNative
import UIKit

/// Stops a page kept out of sight from opening Safari or another app over the page on screen. Hotwire's router
/// decides such links before any navigator delegate hears of them, so the check runs as the router's first handler.
final class PagePoolLeaveCheck: RouteDecisionHandler {
    let name = "page-pool-leave-check"

    private weak var pool: PagePool?

    init(pool: PagePool) {
        self.pool = pool
    }

    func matches(location: URL, configuration: Navigator.Configuration) -> Bool {
        guard let pool, !isAppUrl(location.absoluteString), pool.hostId(named: configuration.name) != nil else { return false }
        return !pool.isOnScreenForATap(configuration.name)
    }

    func handle(location: URL, configuration: Navigator.Configuration, navigator: Navigator) -> Router.Decision {
        PagePoolEvents.fallback("leaving the app refused, its page is out of sight", ("page", configuration.name))
        return .cancel
    }
}
