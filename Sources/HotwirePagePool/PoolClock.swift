import Foundation

/// Seconds from an arbitrary start. CLOCK_MONOTONIC on iOS keeps counting while
/// the phone sleeps, unlike CLOCK_UPTIME_RAW and systemUptime, so time away counts.
enum PoolClock {
    private static let source = CLOCK_MONOTONIC

    static func now() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(source)) / 1_000_000_000
    }
}
