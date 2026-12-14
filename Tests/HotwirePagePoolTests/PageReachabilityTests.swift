import HotwireNative
import WebKit
import XCTest

@testable import HotwirePagePool

/// Taps and VoiceOver reach only the page on screen, never one covering it or loading behind it.
final class PageReachabilityTests: PagePoolTestCase {

    func testACoverTakenAwayWhileThePageUnderItDrawsLeavesThatPageReachable() {
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        let content = UIView()
        parent.view.addSubview(content)
        let containers = PageContainers(parent: parent, contentView: content)
        var announced: [UIView] = []
        containers.announce = { announced.append($0) }
        let leaving = UIViewController()
        let coming = UIViewController()
        containers.add(leaving)
        containers.add(coming)
        containers.show(current: leaving, loading: nil)
        containers.show(current: coming, loading: nil, cover: leaving)
        XCTAssertFalse(coming.view.isUserInteractionEnabled, "precondition: covered")

        // Memory runs low, and the page covering it goes before it has drawn.
        containers.remove(leaving)

        XCTAssertTrue(coming.view.isUserInteractionEnabled)
        XCTAssertFalse(coming.view.accessibilityElementsHidden)
        XCTAssertTrue(announced.last === coming.view, "VoiceOver moves to it")

        containers.uncover()
        XCTAssertTrue(coming.view.isUserInteractionEnabled, "uncovering later changes nothing")
        XCTAssertEqual(announced.count, 1, "and isn't announced twice")
    }

    func testThePagesBeingArrangedAgainWhileAPageDrawsLeaveItCovered() {
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        let content = UIView()
        parent.view.addSubview(content)
        let containers = PageContainers(parent: parent, contentView: content)
        var announced: [UIView] = []
        containers.announce = { announced.append($0) }
        let leaving = UIViewController()
        let coming = UIViewController()
        let spare = UIViewController()
        [leaving, coming, spare].forEach(containers.add)
        containers.show(current: leaving, loading: nil)
        containers.show(current: coming, loading: nil, cover: leaving)

        // A spare starts out of sight before the page coming back has drawn.
        containers.show(current: coming, loading: spare)

        XCTAssertTrue(containers.cover === leaving)
        XCTAssertTrue(content.subviews.last === leaving.view, "the page coming back isn't seen before it has drawn")
        XCTAssertFalse(coming.view.isUserInteractionEnabled)
        XCTAssertTrue(announced.isEmpty)

        containers.uncover()
        XCTAssertTrue(coming.view.isUserInteractionEnabled)
        XCTAssertTrue(announced.last === coming.view, "VoiceOver moves to it once it has drawn")
    }

    func testACoverReusedForTheNextLoadUncoversThePageOnScreenAndMovesVoiceOverToIt() {
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        let content = UIView()
        parent.view.addSubview(content)
        let containers = PageContainers(parent: parent, contentView: content)
        var announced: [UIView] = []
        containers.announce = { announced.append($0) }
        let leaving = UIViewController()
        let coming = UIViewController()
        [leaving, coming].forEach(containers.add)
        containers.show(current: leaving, loading: nil)
        containers.show(current: coming, loading: nil, cover: leaving)

        // A tap reuses the page still covering, before the page under it has drawn.
        containers.show(current: coming, loading: leaving)

        XCTAssertNil(containers.cover)
        XCTAssertTrue(coming.view.isUserInteractionEnabled)
        XCTAssertTrue(announced.last === coming.view)
    }

    func testThePageOnScreenGoingTakesItsCoverWithIt() {
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        let content = UIView()
        parent.view.addSubview(content)
        let containers = PageContainers(parent: parent, contentView: content)
        var announced: [UIView] = []
        containers.announce = { announced.append($0) }
        let main = UIViewController()
        let coming = UIViewController()
        [main, coming].forEach(containers.add)
        containers.show(current: main, loading: nil)
        containers.show(current: coming, loading: nil, cover: main)

        // Signing in again lets every page but main go.
        containers.remove(coming)
        containers.show(current: main, loading: nil)

        XCTAssertNil(containers.cover)
        XCTAssertTrue(main.view.isUserInteractionEnabled)
        XCTAssertFalse(main.view.accessibilityElementsHidden)
        XCTAssertTrue(announced.last === main.view, "VoiceOver moves to it")
    }

    func testVoiceOverMovesToThePageOnScreenOnceNothingCoversIt() {
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        let content = UIView()
        parent.view.addSubview(content)
        let containers = PageContainers(parent: parent, contentView: content)
        var announced: [UIView] = []
        containers.announce = { announced.append($0) }
        let first = UIViewController()
        let second = UIViewController()
        containers.add(first)
        containers.add(second)

        containers.show(current: first, loading: nil)
        XCTAssertTrue(announced.isEmpty, "the first page isn't a change")
        containers.show(current: second, loading: nil, cover: first)
        XCTAssertTrue(second.view.accessibilityElementsHidden, "VoiceOver doesn't reach a page still covered")
        XCTAssertTrue(first.view.accessibilityElementsHidden, "or the page covering it, which is leaving")
        XCTAssertTrue(announced.isEmpty)

        containers.uncover()
        XCTAssertFalse(second.view.accessibilityElementsHidden)
        XCTAssertTrue(announced.last === second.view)

        containers.show(current: first, loading: nil)
        XCTAssertTrue(announced.last === first.view)
        XCTAssertEqual(announced.count, 2)
    }

    func testOnlyThePageOnScreenTakesTapsAndVoiceOver() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = parent
        window.isHidden = false
        defer { window.isHidden = true }
        switchOn()

        pool.navigate(leave)

        let behind = try XCTUnwrap(pool.navigator(for: 1)?.rootViewController.view)
        XCTAssertTrue(containers.loading?.view === behind, "leave loads behind, in the window")
        XCTAssertFalse(behind.isUserInteractionEnabled)
        XCTAssertTrue(behind.accessibilityElementsHidden)
        XCTAssertTrue(pool.main.rootViewController.view.isUserInteractionEnabled)
        XCTAssertFalse(pool.main.rootViewController.view.accessibilityElementsHidden)
    }
}
