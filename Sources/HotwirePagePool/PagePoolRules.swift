import Foundation

/// The numbers the page pool runs by. They match the Android app's.
enum PagePoolRules {
    /// Sent in the user agent as "page-pool: 2"; the site only switches the pool on for this version or later.
    static let contractVersion = 2
    static let userAgentToken = "page-pool: \(contractVersion)"

    // MARK: - Timings the pool keeps

    static let loadTimeout: TimeInterval = 10

    /// A load into a reused web view still showing its old page is asked for natively after this.
    static let stalledLoadGiveUp: TimeInterval = 20

    /// A tap on a page that a finished load just pushed off screen still counts for this long.
    static let lateTapWindow: TimeInterval = 1

    static let quietAfter: TimeInterval = 1

    static let outOfSightGiveUp: TimeInterval = 10

    static let settleWaitLimit: TimeInterval = 10

    /// A failure this soon after a page starts refreshing itself counts as the refresh's.
    static let refreshFailureWindow: TimeInterval = 20

    /// A page comes forward after this even if its web view never says it has drawn.
    static let frameFallback: TimeInterval = 0.5

    static let memoryWarningRest: TimeInterval = 5 * 60

    static let returnCheckAfter: TimeInterval = 5 * 60

    /// Long enough for a notification or link the app came back for to be seen first.
    static let returnCheckDelay: TimeInterval = 1

    // MARK: - What the pool keeps

    static let maxStack = 50

    /// Per session, so a tab that keeps failing, as without a connection, stops being retried.
    static let preloadTries = 3

    // MARK: - The spinner

    static let spinnerRevealDelay: TimeInterval = 0.3

    static let spinnerMinimumVisible: TimeInterval = 0.3
}
