import Foundation

/// Where a page was opened, and on which day, so its tab still finds it after a restore.
struct Opening: Equatable {
    var openedFor: String?
    var landedOn: String?
    var openedOn: DateComponents?
}

/// What the pool saves when iOS closes the app in the background: the page on
/// screen, main's page, the back stack, and where those pages were opened. An
/// address that signs in carries the user's token, so it is never saved.
struct PagePoolSavedState: Equatable {
    static let activityType = "hotwire-page-pool.pages"

    var currentHostId: Int
    var currentURL: String?
    var mainURL: String?
    var stack: [StackEntry]
    var currentOpening: Opening?
    var mainOpening: Opening?

    private enum Key {
        static let currentURL = "currentURL"
        static let mainURL = "mainURL"
        static let stackURLs = "stackURLs"
        static let stackHosts = "stackHosts"
        static let current = "current"
        static let currentOpening = "currentOpening"
        static let mainOpening = "mainOpening"
        static let openedFor = "openedFor"
        static let landedOn = "landedOn"
        static let openedOn = "openedOn"
    }

    init(currentHostId: Int, currentURL: String?, mainURL: String?, stack: [StackEntry], currentOpening: Opening?, mainOpening: Opening?) {
        self.currentHostId = currentHostId
        self.currentURL = currentURL
        self.mainURL = mainURL
        self.stack = stack
        self.currentOpening = currentOpening
        self.mainOpening = mainOpening
    }

    init?(from activity: NSUserActivity, mainHostId: Int) {
        guard activity.activityType == Self.activityType, let info = activity.userInfo else { return nil }
        let urls = info[Key.stackURLs] as? [String] ?? []
        let hosts = info[Key.stackHosts] as? [Int] ?? []
        currentHostId = info[Key.current] as? Int ?? mainHostId
        currentURL = info[Key.currentURL] as? String
        mainURL = info[Key.mainURL] as? String
        stack = zip(urls, hosts).map { StackEntry(url: $0, hostId: $1) }
        currentOpening = Self.readOpening(info[Key.currentOpening])
        mainOpening = Self.readOpening(info[Key.mainOpening])
    }

    func activity() -> NSUserActivity {
        let activity = NSUserActivity(activityType: Self.activityType)
        let entries = stack.filter { !isSignInAddress($0.url) }
        var info: [String: Any] = [
            Key.stackURLs: entries.map(\.url),
            Key.stackHosts: entries.map(\.hostId),
            Key.current: currentHostId
        ]
        info[Key.currentURL] = currentURL.flatMap(Self.saveable)
        info[Key.mainURL] = mainURL.flatMap(Self.saveable)
        info[Key.currentOpening] = currentOpening.map(Self.writeOpening)
        info[Key.mainOpening] = mainOpening.map(Self.writeOpening)
        activity.addUserInfoEntries(from: info)
        return activity
    }

    private static func saveable(_ url: String) -> String? {
        isSignInAddress(url) ? nil : url
    }

    private static func writeOpening(_ opening: Opening) -> [String: Any] {
        var written: [String: Any] = [:]
        written[Key.openedFor] = opening.openedFor.flatMap(saveable)
        written[Key.landedOn] = opening.landedOn.flatMap(saveable)
        if let day = opening.openedOn, let year = day.year, let month = day.month, let date = day.day {
            written[Key.openedOn] = [year, month, date]
        }
        return written
    }

    private static func readOpening(_ value: Any?) -> Opening? {
        guard let opening = value as? [String: Any] else { return nil }
        let parts = opening[Key.openedOn] as? [Int]
        let openedOn = parts.flatMap { $0.count == 3 ? DateComponents(year: $0[0], month: $0[1], day: $0[2]) : nil }
        return Opening(openedFor: opening[Key.openedFor] as? String, landedOn: opening[Key.landedOn] as? String, openedOn: openedOn)
    }
}
