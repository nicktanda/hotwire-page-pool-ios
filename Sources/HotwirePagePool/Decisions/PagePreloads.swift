import Foundation

/// The pages the site says come next, such as the tab bar's tabs. Each loads
/// once a session, so one that memory took back doesn't load again and again.
/// One that failed, or whose web view a tap took before anyone saw it, may load again.
final class PagePreloads {
    private var wanted: [String] = []
    private var loaded: [String] = []

    private var failedSinceMovedOn: [String] = []

    private var failures: [String: Int] = [:]

    func set(_ urls: [String]) {
        wanted = urls
    }

    func next(live: (String) -> Bool) -> String? {
        wanted.first { url in !loaded.contains { samePage($0, url) } && !live(url) }
    }

    /// A failed page may load ahead again once the person moves on, up to `PagePoolRules.preloadTries` times a session.
    func failed(_ url: String) {
        guard let listed = listed(as: url) else { return }
        let failed = (failures[listed] ?? 0) + 1
        failures[listed] = failed
        if failed < PagePoolRules.preloadTries { failedSinceMovedOn.append(listed) }
    }

    func tryFailedAgain() {
        for url in failedSinceMovedOn { loaded.removeAll { samePage($0, url) } }
        failedSinceMovedOn = []
    }

    func listed(as url: String) -> String? {
        wanted.first { samePage($0, url) }
    }

    /// Counts a page the site redirected elsewhere, as a calendar page is to today's date.
    func lists(_ page: LivePage, today: DateComponents) -> Bool {
        wanted.contains { page.isAt($0, today: today) }
    }

    func loading(_ url: String) {
        loaded.append(url)
    }

    func loadAgain(_ url: String) {
        guard let listed = listed(as: url) else { return }
        loaded.removeAll { samePage($0, listed) }
    }

    func forgetSession() {
        wanted = []
        loaded = []
        failedSinceMovedOn = []
        failures = [:]
    }
}
