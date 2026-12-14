import XCTest

@testable import HotwirePagePool

final class PagePoolSavedStateTests: SiteTestCase {
    private let inbox = "https://app.example.com/app/inbox"
    private let signIn = "https://app.example.com/login/auth_from_access_token/secret-token"

    private func roundTrip(_ saved: PagePoolSavedState) -> PagePoolSavedState? {
        PagePoolSavedState(from: saved.activity(), mainHostId: PagePool.mainHostId)
    }

    func testThePageOnScreenMainsPageAndTheWayBackComeBack() {
        let day = DateComponents(year: 2026, month: 10, day: 20)
        let saved = PagePoolSavedState(
            currentHostId: 1,
            currentURL: inbox,
            mainURL: "https://app.example.com/app/overview",
            stack: [StackEntry(url: "https://app.example.com/app/overview", hostId: 0), StackEntry(url: inbox, hostId: 1)],
            currentOpening: Opening(openedFor: inbox, landedOn: inbox, openedOn: day),
            mainOpening: nil
        )

        XCTAssertEqual(roundTrip(saved), saved)
    }

    func testTheAddressThatSignsInIsNeverSavedAsItCarriesTheUsersToken() {
        let saved = PagePoolSavedState(
            currentHostId: 0,
            currentURL: signIn,
            mainURL: signIn,
            stack: [StackEntry(url: signIn, hostId: 0)],
            currentOpening: Opening(openedFor: signIn, landedOn: nil, openedOn: nil),
            mainOpening: nil
        )

        XCTAssertFalse(savedBytes(saved.activity()).contains("secret-token"))
    }

    func testAMagicLinksAddressIsNeverSavedEither() {
        let magicLink = "https://app.example.com/login/auth_from_dynamic_magic_link/magic-token"
        let saved = PagePoolSavedState(
            currentHostId: 0,
            currentURL: magicLink,
            mainURL: magicLink,
            stack: [StackEntry(url: magicLink, hostId: 0)],
            currentOpening: nil,
            mainOpening: nil
        )

        XCTAssertFalse(savedBytes(saved.activity()).contains("magic-token"))
    }

    func testAnActivityOfAnotherKindIsNotThePools() {
        XCTAssertNil(PagePoolSavedState(from: NSUserActivity(activityType: "other"), mainHostId: PagePool.mainHostId))
    }

    /// What would be written out for `activity`, as text, so a token held anywhere in it shows, not just in its description.
    private func savedBytes(_ activity: NSUserActivity) -> String {
        let data = (try? NSKeyedArchiver.archivedData(withRootObject: activity.userInfo ?? [:], requiringSecureCoding: false)) ?? Data()
        return String(decoding: data, as: UTF8.self) + (String(data: data, encoding: .utf16LittleEndian) ?? "")
    }
}
