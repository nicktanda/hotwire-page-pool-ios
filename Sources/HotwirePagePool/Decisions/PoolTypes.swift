import Foundation

/// A page the pool is keeping alive, in the navigator `hostId`.
///
/// Some pages redirect as soon as they open: a calendar tab opens the calendar
/// and lands on this week's address. So that tapping the tab again finds this
/// page, it also counts as being at the address it was opened for,
/// `openedFor`, until the user moves it somewhere other than where it landed,
/// `landedOn`.
final class LivePage {
    let hostId: Int
    var url: String?
    var lastShownAt: TimeInterval
    var openedFor: String?
    var landedOn: String?
    var openedOn: DateComponents?
    /// The listed page this was loaded ahead for, kept even if the site sends it elsewhere, so a failure still counts against it.
    var loadedAheadFor: String?

    init(hostId: Int, url: String?, lastShownAt: TimeInterval, openedFor: String? = nil, landedOn: String? = nil) {
        self.hostId = hostId
        self.url = url
        self.lastShownAt = lastShownAt
        self.openedFor = openedFor
        self.landedOn = landedOn
    }

    /// Whether this page is at `address`. The address it was opened for only
    /// counts on the day it was opened, since tomorrow the same tab redirects
    /// to a different week.
    func isAt(_ address: String, today: DateComponents) -> Bool {
        samePage(url, address) || (openedOn == today && samePage(openedFor, address))
    }

    func openFor(_ address: String, today: DateComponents) {
        loadedAheadFor = nil
        url = address
        openedFor = address
        landedOn = nil
        openedOn = today
    }

    func forgetAddress() {
        url = nil
        openedFor = nil
        landedOn = nil
        openedOn = nil
    }
}

/// One step in the app's back stack: the page at `url`, kept in the navigator `hostId`.
struct StackEntry: Equatable {
    let url: String
    var hostId: Int
}

/// What the pool should do for a navigation, as decided by `PagePoolState`.
enum PoolAction: Equatable {
    /// The page is already alive in `hostId`: bring it on screen.
    case show(hostId: Int)

    /// Load `url` into `hostId`, opening a new navigator for it when `create` is
    /// true. `warm` is true when `hostId` is the spare web view kept ready.
    case load(hostId: Int, url: String, create: Bool, warm: Bool = false)

    /// Cancel the page loading behind in `hostId`, and stay on the page on screen.
    case cancel(hostId: Int)

    var hostId: Int {
        switch self {
        case .show(let hostId), .load(let hostId, _, _, _), .cancel(let hostId): return hostId
        }
    }
}
