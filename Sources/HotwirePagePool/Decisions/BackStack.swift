import Foundation

/// Never holds the same page twice in a row, so back always leaves the page on
/// screen. The same page further down is real history, as when the user goes
/// from Overview to Inbox and back to Overview.
final class BackStack {
    private var entries: [StackEntry] = []

    var count: Int { entries.count }

    var top: StackEntry? { entries.last }

    var all: [StackEntry] { entries }

    var isEmpty: Bool { entries.isEmpty }

    func anyBelowTop(_ hostId: Int, isThere: (String) -> Bool) -> Bool {
        entries.dropLast().contains { $0.hostId == hostId && isThere($0.url) }
    }

    func push(_ entry: StackEntry) {
        if let top = entries.last, samePage(top.url, entry.url) {
            entries[entries.count - 1] = entry
        } else {
            entries.append(entry)
        }
        while entries.count > PagePoolRules.maxStack { entries.removeFirst() }
    }

    func replaceTop(_ entry: StackEntry) {
        entries[entries.count - 1] = entry
        dropRepeatBelowTop()
    }

    /// Doesn't settle repeats, because a page still loading behind may yet move on.
    func updateTop(_ entry: StackEntry) {
        entries[entries.count - 1] = entry
    }

    /// Returns the entry now on top, which is where back goes.
    func pop() -> StackEntry {
        entries.removeLast()
        return entries[entries.count - 1]
    }

    func setTopHost(_ hostId: Int) {
        entries[entries.count - 1].hostId = hostId
    }

    func dropRepeatBelowTop() {
        if entries.count > 1, let top = entries.last, samePage(entries[entries.count - 2].url, top.url) {
            entries.remove(at: entries.count - 2)
        }
    }

    func replace(with saved: [StackEntry]) {
        entries = Array(saved.suffix(PagePoolRules.maxStack))
    }

    func keepTopOnly() {
        entries = entries.last.map { [$0] } ?? []
    }

    func clear() {
        entries.removeAll()
    }

    func add(_ entry: StackEntry) {
        entries.append(entry)
    }
}
