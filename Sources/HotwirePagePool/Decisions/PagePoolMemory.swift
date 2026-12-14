import Foundation

// Parity deviation: Android also drops hidden pages when the phone says
// it is low on memory. iOS has no such signal for the web views' own processes,
// which the app's memory doesn't include, so it ends a hidden page's web view
// itself when it needs the memory, and Hotwire loads that page again. iOS's
// memory warning still drops every hidden page.

// Parity deviation: Android keeps 2 pages at 2GB or less or on a low-RAM device, 4 at 3GB and 6 above, since its web views
// share one renderer and a page out of sight is paused. Each iOS web view runs in its own process, so iOS keeps 2 pages at 2GB
// or less, 3 at 3GB, 4 at 4GB, 5 at 6GB and 6 above, with no low-RAM rule, until what a page costs is measured here.

/// How many pages the device can keep alive.
enum PagePoolMemory {
    private static let gigabyte: UInt64 = 1024 * 1024 * 1024

    /// How many pages, including main, a device with `totalMemory` bytes of RAM can keep alive.
    static func capacity(forTotalMemory totalMemory: UInt64) -> Int {
        switch totalMemory {
        case ...(2 * gigabyte): return 2
        case ...(3 * gigabyte): return 3
        case ...(4 * gigabyte): return 4
        case ...(6 * gigabyte): return 5
        default: return 6
        }
    }
}
