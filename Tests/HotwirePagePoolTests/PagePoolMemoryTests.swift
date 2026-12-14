import XCTest

@testable import HotwirePagePool

final class PagePoolMemoryTests: SiteTestCase {
    private let gigabyte: UInt64 = 1024 * 1024 * 1024

    func testCapacityFollowsTheDevicesMemory() {
        XCTAssertEqual(PagePoolMemory.capacity(forTotalMemory: 2 * gigabyte), 2)
        XCTAssertEqual(PagePoolMemory.capacity(forTotalMemory: 3 * gigabyte), 3)
        XCTAssertEqual(PagePoolMemory.capacity(forTotalMemory: 4 * gigabyte), 4)
        XCTAssertEqual(PagePoolMemory.capacity(forTotalMemory: 6 * gigabyte), 5)
        XCTAssertEqual(PagePoolMemory.capacity(forTotalMemory: 8 * gigabyte), 6)
    }
}
