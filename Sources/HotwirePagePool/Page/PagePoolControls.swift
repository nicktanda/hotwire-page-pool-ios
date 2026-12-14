import Foundation

/// What a page's message handler may ask of the pool. It is a protocol so tests can use a fake pool.
protocol PagePoolControls: AnyObject {
    var switchedOn: Bool { get }
    var hasPendingLoad: Bool { get }
    func isCurrent(_ name: String) -> Bool
    func leftScreenForALoad(_ name: String) -> Bool
    func navigate(_ url: URL)
    func backFrom(_ name: String)
    func cancelLoad()
    func onPageLoaded(_ name: String, owner: String, keep: Bool, enabled: Bool)
    func onPreloadsListed(_ name: String, paths: String)
    func onLoaded(_ name: String, url: String)
    func onDocumentStarted(_ name: String)
    func onLoadFailed(_ name: String, url: String, inPage: Bool)
    func onRefreshingInPlace(_ name: String)
    func onRefreshEnded(_ name: String)
    func onTyping(_ name: String, typing: Bool)
    func onPageSettled(_ name: String, settled: Bool)
    func onDataChanged(_ name: String)
    func onLookChanged(_ name: String)
    func reloadPage(_ name: String)
    func onPageInvalidated(_ name: String, url: String)
}

extension PagePoolControls {
    /// The page on screen, or the one that only just left it for a page loading
    /// behind. Messages arrive a moment after they're sent, so a tap made just
    /// before still counts.
    func isOnScreenForATap(_ name: String) -> Bool {
        isCurrent(name) || leftScreenForALoad(name)
    }
}
