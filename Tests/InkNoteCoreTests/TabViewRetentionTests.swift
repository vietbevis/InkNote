import XCTest
@testable import InkNoteCore

final class TabViewRetentionTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private let policy = TabViewRetention()

    private func id(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    private func e(_ n: Int, selected: Bool = false, busy: Bool = false, ago: TimeInterval) -> TabViewRetention.Entry {
        .init(id: id(n), isSelected: selected, isBusy: busy, lastViewed: now - ago)
    }

    func testDefaultsAreTenMinutesAndSixTabs() {
        XCTAssertEqual(TabViewRetention.defaultIdleLimit, 600)
        XCTAssertEqual(TabViewRetention.defaultMaxLiveViews, 6)
        XCTAssertEqual(policy.idleLimit, 600)
        XCTAssertEqual(policy.maxLiveViews, 6)
    }

    func testSelectedTabsAreNeverDiscarded() {
        let live = [e(1, selected: true, ago: 3600), e(2, selected: true, ago: 3600)]
        XCTAssertEqual(policy.discards(among: live, now: now), [])
        XCTAssertEqual(policy.pressureDiscards(among: live), [])
    }

    func testIdleLimitIsInclusive() {
        XCTAssertEqual(policy.discards(among: [e(1, ago: 600)], now: now), [id(1)])
        XCTAssertEqual(policy.discards(among: [e(1, ago: 599)], now: now), [])
    }

    func testCapDiscardsLeastRecentlyViewedFirst() {
        let live = [e(0, selected: true, ago: 0)] + (1...7).map { e($0, ago: TimeInterval($0)) }
        XCTAssertEqual(policy.discards(among: live, now: now), [id(7), id(6)])
    }

    func testIdleDiscardsCountTowardCap() {
        let live = [e(0, selected: true, ago: 0)] + (1...5).map { e($0, ago: TimeInterval($0)) } + [e(6, ago: 700)]
        XCTAssertEqual(policy.discards(among: live, now: now), [id(6)])
    }

    func testCapNeverDropsSelectedOrBusy() {
        let selected = (1...7).map { e($0, selected: true, ago: 0) }
        XCTAssertEqual(policy.discards(among: selected + [e(8, busy: true, ago: 900)], now: now), [])
        XCTAssertEqual(policy.discards(among: selected + [e(8, ago: 1)], now: now), [id(8)])
    }

    func testPressureDiscardsEveryBackgroundTabOldestFirst() {
        let live = [e(0, selected: true, ago: 0), e(1, ago: 5), e(2, ago: 50), e(3, busy: true, ago: 9)]
        XCTAssertEqual(policy.pressureDiscards(among: live), [id(2), id(1)])
    }

    func testNextCheckIsEarliestBackgroundDeadline() {
        let live = [e(0, selected: true, ago: 10_000), e(1, ago: 100), e(2, ago: 500)]
        XCTAssertEqual(policy.nextCheck(among: live, now: now), now + 100)
        let none = [e(0, selected: true, ago: 1), e(1, busy: true, ago: 1)]
        XCTAssertNil(policy.nextCheck(among: none, now: now))
    }

    func testEmptyInputIsSafe() {
        XCTAssertEqual(policy.discards(among: [], now: now), [])
        XCTAssertEqual(policy.pressureDiscards(among: []), [])
        XCTAssertNil(policy.nextCheck(among: [], now: now))
    }
}
