import XCTest
import CoreGraphics
@testable import InkNoteCore

final class TabDragMachineTests: XCTestCase {
    private let src = UUID(), w2 = UUID(), w3 = UUID()
    private let origin = 1

    private func make(singleTab: Bool = false, canLeave: Bool = true) -> TabDragMachine {
        TabDragMachine(tab: UUID(), sourceWindow: src, originIndex: origin, singleTab: singleTab,
                       canLeaveWindow: canLeave, start: CGPoint(x: 100, y: 20))
    }

    private func move(_ m: inout TabDragMachine, x: CGFloat, index: Int) -> [TabDragMachine.Effect] {
        m.move(to: CGPoint(x: x, y: 20), barIndex: index, outsideBar: false, hit: nil)
    }

    func testSmallMoveStaysPressed() {
        var m = make()
        XCTAssertEqual(move(&m, x: 103, index: 0), [])
        XCTAssertEqual(m.phase, .pressed(start: CGPoint(x: 100, y: 20)))
    }

    func testPastStartDistanceStartsReordering() {
        var m = make()
        XCTAssertEqual(move(&m, x: 105, index: 0), [.reorder(index: 0)])
        XCTAssertEqual(m.phase, .reordering(index: 0))
    }

    func testReorderEmitsOnlyOnIndexChange() {
        var m = make()
        _ = move(&m, x: 105, index: 0)
        XCTAssertEqual(move(&m, x: 110, index: 0), [])
        XCTAssertEqual(move(&m, x: 300, index: 2), [.reorder(index: 2)])
    }

    func testReleaseWhilePressedIsClick() {
        var m = make()
        XCTAssertEqual(m.release(), [])
        XCTAssertEqual(m.phase, .idle)
    }

    func testReleaseCommitsReorder() {
        var m = make()
        _ = move(&m, x: 105, index: 0)
        _ = move(&m, x: 300, index: 2)
        XCTAssertEqual(m.release(), [.commitReorder(index: 2)])
        XCTAssertEqual(m.phase, .idle)
    }

    func testCancelReorderingRestoresOrigin() {
        var m = make()
        _ = move(&m, x: 105, index: 0)
        XCTAssertEqual(m.cancel(), [.restore(originWindow: src, originIndex: origin)])
        XCTAssertEqual(m.phase, .idle)
    }

    func testIdleIgnoresEverything() {
        var m = make()
        _ = m.release()
        XCTAssertEqual(move(&m, x: 300, index: 2), [])
        XCTAssertEqual(m.release(), [])
        XCTAssertEqual(m.cancel(), [])
        XCTAssertEqual(m.phase, .idle)
    }

    private func floating() -> TabDragMachine {
        var m = make(singleTab: true)
        _ = move(&m, x: 105, index: 0)
        return m
    }

    private func attached(_ w: UUID, _ i: Int) -> TabDragMachine {
        var m = floating()
        _ = hitMove(&m, .init(window: w, index: i))
        return m
    }

    private func hitMove(_ m: inout TabDragMachine, _ hit: TabDragMachine.BarHit?) -> [TabDragMachine.Effect] {
        m.move(to: .zero, barIndex: 0, outsideBar: true, hit: hit)
    }

    /// Move inside the bar the tab is attached to.
    private func barMove(_ m: inout TabDragMachine, index: Int, outside: Bool = false,
                         hit: TabDragMachine.BarHit? = nil) -> [TabDragMachine.Effect] {
        m.move(to: .zero, barIndex: index, outsideBar: outside, hit: hit)
    }

    func testSingleTabPressDoesNotReorder() {
        var m = make(singleTab: true, canLeave: false)
        XCTAssertEqual(move(&m, x: 200, index: 1), [])
        XCTAssertEqual(m.phase, .pressed(start: CGPoint(x: 100, y: 20)))
    }

    func testExactThresholdDistanceDoesNotStartDrag() {
        var m = make()
        XCTAssertEqual(move(&m, x: 104, index: 0), [])
        XCTAssertEqual(m.phase, .pressed(start: CGPoint(x: 100, y: 20)))
    }

    func testLeavingBarDetaches() {
        var m = make()
        _ = move(&m, x: 105, index: 0)
        XCTAssertEqual(m.move(to: CGPoint(x: 105, y: 100), barIndex: 0, outsideBar: true, hit: nil), [.detach])
        XCTAssertEqual(m.phase, .floating)
    }

    func testBusyTabOutsideBarKeepsReordering() {
        var m = make(canLeave: false)
        _ = move(&m, x: 105, index: 0)
        let e = m.move(to: CGPoint(x: 105, y: 100), barIndex: 1, outsideBar: true, hit: nil)
        XCTAssertFalse(e.contains(.detach))
        XCTAssertEqual(m.phase, .reordering(index: 1))
    }

    func testSingleTabDetachesOnFirstMove() {
        var m = make(singleTab: true)
        XCTAssertEqual(move(&m, x: 105, index: 0), [.detach])
        XCTAssertEqual(m.phase, .floating)
    }

    func testSingleBusyTabDoesNothing() {
        var m = make(singleTab: true, canLeave: false)
        XCTAssertEqual(move(&m, x: 105, index: 0), [])
        XCTAssertEqual(m.phase, .pressed(start: CGPoint(x: 100, y: 20)))
    }

    func testFloatingOverBarAttaches() {
        var m = floating()
        XCTAssertEqual(hitMove(&m, .init(window: w2, index: 1)), [.attach(window: w2, index: 1)])
        XCTAssertEqual(m.phase, .attached(window: w2, index: 1))
    }

    func testFloatingWithoutHitStaysFloating() {
        var m = floating()
        XCTAssertEqual(hitMove(&m, nil), [])
        XCTAssertEqual(m.phase, .floating)
    }

    func testAttachedMoveReorders() {
        var m = attached(w2, 1)
        XCTAssertEqual(barMove(&m, index: 3), [.reorder(index: 3)])
        XCTAssertEqual(barMove(&m, index: 3), [])
        XCTAssertEqual(m.phase, .attached(window: w2, index: 3))
    }

    func testAttachedIgnoresOtherBarsUntilItLeaves() {
        var m = attached(w2, 1)
        XCTAssertEqual(barMove(&m, index: 1, hit: .init(window: w3, index: 0)), [])
        XCTAssertEqual(m.phase, .attached(window: w2, index: 1))
    }

    func testAttachedLeaveBarDetaches() {
        var m = attached(w2, 1)
        XCTAssertEqual(barMove(&m, index: 1, outside: true), [.detachFrom(window: w2)])
        XCTAssertEqual(m.phase, .floating)
        XCTAssertEqual(hitMove(&m, .init(window: w3, index: 0)), [.attach(window: w3, index: 0)])
        XCTAssertEqual(m.phase, .attached(window: w3, index: 0))
    }

    func testReattachToSourceBar() {
        var m = make()
        _ = move(&m, x: 105, index: 1)
        _ = m.move(to: CGPoint(x: 105, y: 100), barIndex: 1, outsideBar: true, hit: nil)
        XCTAssertEqual(hitMove(&m, .init(window: w2, index: 0)), [.attach(window: w2, index: 0)])
        XCTAssertEqual(barMove(&m, index: 0, outside: true), [.detachFrom(window: w2)])
        XCTAssertEqual(hitMove(&m, .init(window: src, index: 2)), [.attach(window: src, index: 2)])
        XCTAssertEqual(barMove(&m, index: 0), [.reorder(index: 0)])
        XCTAssertEqual(m.phase, .attached(window: src, index: 0))
    }

    func testReleaseWhileAttachedCommitsInPlace() {
        var m = attached(w2, 1)
        _ = barMove(&m, index: 3)
        XCTAssertEqual(m.release(), [.commitAttached(window: w2, index: 3)])
        XCTAssertEqual(m.phase, .idle)
    }

    func testReleaseFloatingCommitsWindow() {
        var m = floating()
        XCTAssertEqual(m.release(), [.commitFloating])
        XCTAssertEqual(m.phase, .idle)
    }

    func testCancelWhileAttachedRestoresOrigin() {
        var m = attached(w2, 1)
        _ = barMove(&m, index: 3)
        XCTAssertEqual(m.cancel(), [.restore(originWindow: src, originIndex: origin)])
        XCTAssertEqual(m.phase, .idle)
    }

    func testEscapeWhileFloatingRestoresOrigin() {
        var m = floating()
        XCTAssertEqual(m.cancel(), [.restore(originWindow: src, originIndex: origin)])
        XCTAssertEqual(m.phase, .idle)
    }
}
