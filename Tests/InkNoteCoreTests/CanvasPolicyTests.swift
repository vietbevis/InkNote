import XCTest
@testable import InkNoteCore

final class ViewRecyclingPolicyTests: XCTestCase {
    func testBusyViewSurvivesOutsideVisibleRange() {
        let plan = ViewRecyclingPolicy.plan(visible: 10..<14, busy: [2], current: [2, 3], focus: 11, maxLive: 16)
        XCTAssertTrue(plan.keep.contains(2))
        XCTAssertFalse(plan.recycle.contains(2))
        XCTAssertEqual(plan.recycle, [3])
        XCTAssertEqual(plan.create, [10, 11, 12, 13])
    }

    func testNothingChangesWhenViewsMatch() {
        let plan = ViewRecyclingPolicy.plan(visible: 0..<3, busy: [], current: [0, 1, 2], focus: 1, maxLive: 16)
        XCTAssertTrue(plan.create.isEmpty)
        XCTAssertTrue(plan.recycle.isEmpty)
        XCTAssertEqual(plan.keep, [0, 1, 2])
    }

    func testCapKeepsPagesNearestFocusAndAllBusy() {
        let plan = ViewRecyclingPolicy.plan(visible: 0..<100, busy: [90], current: [], focus: 50, maxLive: 16)
        XCTAssertEqual(plan.keep.count, 16)
        XCTAssertTrue(plan.keep.contains(90))
        XCTAssertTrue(plan.keep.contains(50))
        XCTAssertFalse(plan.keep.contains(0))
    }

    func testBusyViewsExceedingCapAreStillKept() {
        let plan = ViewRecyclingPolicy.plan(visible: 0..<50, busy: [1, 2, 3], current: [1, 2, 3], focus: 25, maxLive: 2)
        XCTAssertTrue(plan.keep.isSuperset(of: [1, 2, 3]))
    }
}

final class DebouncerTests: XCTestCase {
    final class Harness {
        var now: TimeInterval = 0
        var pending: [(due: TimeInterval, block: () -> Void)] = []
        var fired = 0
        lazy var debouncer = Debouncer(delay: 0.25, clock: { [unowned self] in self.now },
                                       schedule: { [unowned self] d, b in self.pending.append((self.now + d, b)) },
                                       action: { [unowned self] in self.fired += 1 })
        func advance(to t: TimeInterval) {
            while let i = pending.indices.filter({ pending[$0].due <= t }).min(by: { pending[$0].due < pending[$1].due }) {
                let item = pending.remove(at: i)
                now = max(now, item.due)
                item.block()
            }
            now = t
        }
    }

    func testFiresOnceAfter250msIdle() {
        let h = Harness()
        h.debouncer.trigger()
        XCTAssertFalse(h.debouncer.isIdle)
        h.advance(to: 0.24)
        XCTAssertEqual(h.fired, 0)
        h.advance(to: 0.26)
        XCTAssertEqual(h.fired, 1)
        XCTAssertTrue(h.debouncer.isIdle)
        h.advance(to: 5)
        XCTAssertEqual(h.fired, 1)
    }

    func testRepeatedChangesDelayFiring() {
        let h = Harness()
        for t in stride(from: 0.0, through: 1.0, by: 0.1) { h.advance(to: t); h.debouncer.trigger() }
        XCTAssertEqual(h.fired, 0, "không bắn khi còn thay đổi liên tục")
        h.advance(to: 1.3)
        XCTAssertEqual(h.fired, 1)
    }
}
