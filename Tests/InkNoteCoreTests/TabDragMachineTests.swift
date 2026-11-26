import XCTest
import CoreGraphics
@testable import InkNoteCore

final class TabDragMachineTests: XCTestCase {
    private func make(singleTab: Bool = false) -> TabDragMachine {
        TabDragMachine(tab: UUID(), sourceWindow: UUID(), singleTab: singleTab,
                       canLeaveWindow: true, start: CGPoint(x: 100, y: 20))
    }

    private func move(_ m: inout TabDragMachine, x: CGFloat, index: Int) -> [TabDragMachine.Effect] {
        m.move(to: CGPoint(x: x, y: 20), sourceIndex: index, outsideSourceBar: false, hit: nil)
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

    func testCancelReorderingCancels() {
        var m = make()
        _ = move(&m, x: 105, index: 0)
        XCTAssertEqual(m.cancel(), [.cancel])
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
}
