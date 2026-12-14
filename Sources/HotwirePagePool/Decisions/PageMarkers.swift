import Foundation

/// Decides what the pool should do with what each page says about itself, as
/// page-pool.js reports it: whether the site has the pool switched on, whose
/// session the page shows, and whether it may be kept once the user leaves it.
final class PageMarkers {
    enum Outcome {
        /// Nothing for the pool to do.
        case none

        /// The page on screen, or the one loading, says the site has the pool switched off.
        case switchOff

        /// A hidden page disagrees with the rest, so that page alone is dropped.
        case letGo

        /// The page on screen, or the one loading, shows a different user's session.
        case sessionChanged
    }

    /// Whether the site has the pool switched on.
    private(set) var enabled = false

    /// Whether the site had the pool on at any point since the app started.
    private(set) var wasOn = false

    private var sessionOwner: String?

    /// Set after a fault until the app starts afresh, outliving this pool, as a new scene brings a new pool without ending the app.
    static var faultedThisRun = false

    private var offForThisRun: Bool { Self.faultedThisRun }

    private var notKept = Set<Int>()

    /// A page has loaded and reported its markers. `decides` is true for the
    /// page on screen or the one loading: only those can switch the pool off or
    /// change the session. A hidden page can load after the user has already
    /// signed out or switched account, since every page shares one cookie
    /// store, so when a hidden page disagrees, only that page is dropped.
    func onPageLoaded(_ hostId: Int, owner: String, keep: Bool, enabled: Bool, decides: Bool) -> Outcome {
        guard enabled, !offForThisRun else {
            if !self.enabled { return .none }
            return decides ? .switchOff : .letGo
        }
        self.enabled = true
        wasOn = true
        if keep { notKept.remove(hostId) } else { notKept.insert(hostId) }

        guard let previous = sessionOwner, previous != owner else {
            sessionOwner = owner
            return .none
        }
        guard decides else { return .letGo }
        sessionOwner = owner
        return .sessionChanged
    }

    /// False for a page marked page-pool=skip, which is dropped once the user
    /// leaves it. A skip page holding typing the user hasn't sent is kept anyway,
    /// so a half-filled form is still there when they come back.
    func isKept(_ hostId: Int) -> Bool { !notKept.contains(hostId) }

    func forget(_ hostId: Int) {
        notKept.remove(hostId)
    }

    func forgetSession() {
        sessionOwner = nil
    }

    func switchOffForThisRun() {
        Self.faultedThisRun = true
        switchOff()
    }

    func switchOff() {
        enabled = false
        sessionOwner = nil
    }
}
