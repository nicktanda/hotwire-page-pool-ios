import Foundation

/// Tracks pages refreshing themselves in place. A page whose refresh fails soon
/// after it started, say with no signal, keeps what it was showing rather than
/// showing an error.
final class RefreshesInPlace {
    private var startedAt: [Int: TimeInterval] = [:]
    private let now: () -> TimeInterval

    init(now: @escaping () -> TimeInterval) {
        self.now = now
    }

    func start(_ hostId: Int) {
        startedAt[hostId] = now()
    }

    func end(_ hostId: Int) {
        startedAt.removeValue(forKey: hostId)
    }

    func takeFailure(_ hostId: Int) -> Bool {
        guard let started = startedAt.removeValue(forKey: hostId) else { return false }
        return now() - started <= PagePoolRules.refreshFailureWindow
    }
}
