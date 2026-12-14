import Foundation

/// The page loading behind the page on screen. A reused navigator can still
/// report the page it held before, and a cancelled load can report late, so
/// both are remembered and not taken for the new page's reports.
final class LoadInProgress {
    /// `replacedURL` is cleared once this load's own visit has started, while
    /// `previousURL` keeps it for telling the old page's failure from this load's.
    struct Load {
        let hostId: Int
        let stackBefore: [StackEntry]
        let token: Int
        let url: String
        var replacedURL: String?
        let previousURL: String?
        var intoSpare = false
    }

    private(set) var current: Load?

    private var lastToken = 0

    private var leftBehind: [Int: String] = [:]

    /// Each navigator's spare address, kept until the navigator goes, as no page the person asks for is ever there.
    private var spares: [Int: String] = [:]

    func begin(_ hostId: Int, url: String, stackBefore: [StackEntry], heldBefore: String?, isNew: Bool, intoSpare: Bool = false) {
        let leftThere = leftBehind.removeValue(forKey: hostId)
        let replacedURL = isNew ? nil : heldBefore ?? leftThere
        lastToken += 1
        current = Load(
            hostId: hostId, stackBefore: stackBefore, token: lastToken, url: url, replacedURL: replacedURL, previousURL: replacedURL, intoSpare: intoSpare
        )
    }

    @discardableResult
    func end() -> Load? {
        defer { current = nil }
        return current
    }

    func leftBehind(in hostId: Int, at url: String) {
        leftBehind[hostId] = url
    }

    func spare(in hostId: Int, at url: String) {
        spares[hostId] = url
        leftBehind(in: hostId, at: url)
    }

    func isSpare(_ hostId: Int, url: String) -> Bool {
        samePage(spares[hostId], url)
    }

    func forget(_ hostId: Int) {
        leftBehind[hostId] = nil
        spares[hostId] = nil
    }

    func clear() {
        current = nil
        leftBehind.removeAll()
        spares.removeAll()
    }

    func isPreviousPageFailure(_ hostId: Int, url: String) -> Bool {
        guard let load = current, load.hostId == hostId else { return false }
        return samePage(load.previousURL, url) && !samePage(load.url, url)
    }

    /// This can't catch the old page redirecting somewhere else.
    func isStaleRender(_ hostId: Int, url: String) -> Bool {
        guard let load = current, load.hostId == hostId else { return false }
        return samePage(load.replacedURL, url) && !samePage(load.url, url)
    }

    /// From here on everything the navigator reports is this load's, even a
    /// redirect back to the page it held before.
    func onStarted(_ hostId: Int, token: Int) {
        guard var load = current, load.hostId == hostId, load.token == token else { return }
        load.replacedURL = nil
        current = load
    }
}
