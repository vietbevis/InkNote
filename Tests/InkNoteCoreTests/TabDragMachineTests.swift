import XCTest
import CoreGraphics
@testable import InkNoteCore

final class TabDragMachineTests: XCTestCase {
    private let src = UUID(), w2 = UUID(), w3 = UUID()

    private func make(singleTab: Bool = false, canLeave: Bool = true) -> TabDragMachine {
        TabDragMachine(tab: UUID(), sourceWindow: src, singleTab: singleTab,
                       canLeaveWindow: canLeave, start: CGPoint(x: 100, y: 20))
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

    private func floating() -> TabDragMachine {
        var m = make(singleTab: true)
        _ = move(&m, x: 105, index: 0)
        return m
    }

    private func over(_ w: UUID, _ i: Int) -> TabDragMachine {
        var m = floating()
        _ = m.move(to: .zero, sourceIndex: 0, outsideSourceBar: true, hit: .init(window: w, index: i))
        return m
    }

    private func hitMove(_ m: inout TabDragMachine, _ hit: TabDragMachine.BarHit?) -> [TabDragMachine.Effect] {
        m.move(to: .zero, sourceIndex: 0, outsideSourceBar: true, hit: hit)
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
        XCTAssertEqual(m.move(to: CGPoint(x: 105, y: 100), sourceIndex: 0, outsideSourceBar: true, hit: nil), [.detach])
        XCTAssertEqual(m.phase, .floating)
    }

    func testBusyTabOutsideBarKeepsReordering() {
        var m = make(canLeave: false)
        _ = move(&m, x: 105, index: 0)
        let e = m.move(to: CGPoint(x: 105, y: 100), sourceIndex: 1, outsideSourceBar: true, hit: nil)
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

    func testEnteringForeignBarOpensGap() {
        var m = floating()
        XCTAssertEqual(hitMove(&m, .init(window: w2, index: 1)), [.enterBar(window: w2, index: 1)])
        XCTAssertEqual(m.phase, .overBar(window: w2, index: 1))
    }

    func testFloatingWithoutHitStaysFloating() {
        var m = floating()
        XCTAssertEqual(hitMove(&m, nil), [])
        XCTAssertEqual(m.phase, .floating)
    }

    func testMovingWithinForeignBarMovesGap() {
        var m = over(w2, 1)
        XCTAssertEqual(hitMove(&m, .init(window: w2, index: 3)), [.moveGap(index: 3)])
        XCTAssertEqual(hitMove(&m, .init(window: w2, index: 3)), [])
        XCTAssertEqual(m.phase, .overBar(window: w2, index: 3))
    }

    func testSwitchingBarsLeavesThenEnters() {
        var m = over(w2, 1)
        XCTAssertEqual(hitMove(&m, .init(window: w3, index: 0)),
                       [.leaveBar(window: w2), .enterBar(window: w3, index: 0)])
        XCTAssertEqual(m.phase, .overBar(window: w3, index: 0))
    }

    func testLeavingForeignBarShowsFloatingAgain() {
        var m = over(w2, 1)
        XCTAssertEqual(hitMove(&m, nil), [.leaveBar(window: w2)])
        XCTAssertEqual(m.phase, .floating)
    }

    func testReleaseOverBarMerges() {
        var m = over(w2, 1)
        XCTAssertEqual(m.release(), [.commitMerge(window: w2, index: 1)])
        XCTAssertEqual(m.phase, .idle)
    }

    func testReleaseFloatingCommitsWindow() {
        var m = floating()
        XCTAssertEqual(m.release(), [.commitFloating])
        XCTAssertEqual(m.phase, .idle)
    }

    func testEscapeOverForeignBarLeavesThenCancels() {
        var m = over(w2, 1)
        XCTAssertEqual(m.cancel(), [.leaveBar(window: w2), .cancel])
        XCTAssertEqual(m.phase, .idle)
    }

    func testEscapeWhileFloatingCancels() {
        var m = floating()
        XCTAssertEqual(m.cancel(), [.cancel])
    }

    func testFloatingTabCanMergeBackIntoSource() {
        var m = floating()
        XCTAssertEqual(hitMove(&m, .init(window: src, index: 2)), [.enterBar(window: src, index: 2)])
    }
}
