import Foundation

/// Wraps a callback so it runs as a way into the pool.
typealias Guarded = (@escaping () -> Void) -> () -> Void

// Parity deviation: Android's guard catches an exception in the pool and switches the pool off for the run.
// Swift can't catch a crash, so on iOS the pool's records are checked after each way in, in every build, and the
// pool switches itself off for the run when they disagree.
/// Once the outermost call into the pool has finished, the pages are told what
/// changed and the pool's records are checked.
final class PoolGuard {
    private let afterEach: () -> Void
    private var depth = 0

    init(afterEach: @escaping () -> Void) {
        self.afterEach = afterEach
    }

    func run<T>(_ work: () -> T) -> T {
        depth += 1
        defer {
            depth -= 1
            if depth == 0 { afterEach() }
        }
        return work()
    }

    func callback(_ work: @escaping () -> Void) -> () -> Void {
        { [weak self] in self?.run(work) }
    }
}

/// Uses the main queue rather than a Timer, which waits while the person scrolls.
final class GuardedTimer {
    private let guarded: Guarded
    private var waiting: DispatchWorkItem?

    init(guarded: @escaping Guarded) {
        self.guarded = guarded
    }

    func start(after delay: TimeInterval, _ work: @escaping () -> Void) {
        waiting?.cancel()
        let item = DispatchWorkItem(block: guarded(work))
        waiting = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func cancel() {
        waiting?.cancel()
        waiting = nil
    }
}
