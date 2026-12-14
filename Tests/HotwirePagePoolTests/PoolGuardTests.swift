import XCTest

@testable import HotwirePagePool

final class PoolGuardTests: SiteTestCase {
    func testTheWorkDoneOnTheWayInIsPublishedOnceTheOutermostCallEnds() {
        var published = 0
        let guardian = PoolGuard { published += 1 }

        guardian.run {
            guardian.run { XCTAssertEqual(published, 0) }
            guardian.run {}
            XCTAssertEqual(published, 0, "not while the outer call is still running")
        }

        XCTAssertEqual(published, 1)
    }

    func testACallbackRunsInsideTheGuard() {
        var published = 0
        let guardian = PoolGuard { published += 1 }
        let callback = guardian.callback { XCTAssertEqual(published, 0) }

        callback()

        XCTAssertEqual(published, 1)
    }

    func testATimerRunsItsWorkInsideTheGuard() {
        var published = 0
        let guardian = PoolGuard { published += 1 }
        let timer = GuardedTimer(guarded: guardian.callback)
        var ran = false

        timer.start(after: 0) { ran = true }

        assertEventually("the timer to run") { ran }
        XCTAssertEqual(published, 1)
    }

    func testATimerStartedAgainForgetsTheWorkItHadWaiting() {
        let timer = GuardedTimer { $0 }
        var ran: [String] = []

        timer.start(after: 0) { ran.append("first") }
        timer.start(after: 0) { ran.append("second") }
        drainMainQueue()

        XCTAssertEqual(ran, ["second"])
    }

    func testACancelledTimerRunsNothing() {
        let timer = GuardedTimer { $0 }
        var ran = false

        timer.start(after: 0) { ran = true }
        timer.cancel()
        drainMainQueue()

        XCTAssertFalse(ran)
    }
}
