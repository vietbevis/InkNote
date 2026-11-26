import XCTest
@testable import InkNoteCore

final class TabStripTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    func testInsertAfterSelectedPlacesRightOfSelection() {
        var s = TabStrip(ids: [a, b, c], selected: b)
        s.insertAfterSelected(d)
        XCTAssertEqual(s.ids, [a, b, d, c])
        XCTAssertEqual(s.selected, d)
    }

    func testInsertClampsIndex() {
        var s = TabStrip(ids: [a, b, c], selected: a)
        s.insert(d, at: 99)
        XCTAssertEqual(s.ids.last, d)
        let d2 = UUID()
        s.insert(d2, at: -3)
        XCTAssertEqual(s.ids.first, d2)
    }

    func testInsertIgnoresDuplicateId() {
        var s = TabStrip(ids: [a, b, c], selected: a)
        s.insert(b, at: 0)
        XCTAssertEqual(s.ids, [a, b, c])
        XCTAssertEqual(s.selected, a)
    }

    func testRemoveSelectedSelectsRightNeighbor() {
        var s = TabStrip(ids: [a, b, c], selected: b)
        XCTAssertEqual(s.remove(b), 1)
        XCTAssertEqual(s.selected, c)
    }

    func testRemoveLastSelectedSelectsLeft() {
        var s = TabStrip(ids: [a, b, c], selected: c)
        s.remove(c)
        XCTAssertEqual(s.selected, b)
    }

    func testRemoveOnlyTabLeavesEmpty() {
        var s = TabStrip(ids: [a], selected: a)
        s.remove(a)
        XCTAssertTrue(s.isEmpty)
        XCTAssertNil(s.selected)
    }

    func testRemoveUnselectedKeepsSelection() {
        var s = TabStrip(ids: [a, b, c], selected: b)
        s.remove(a)
        XCTAssertEqual(s.selected, b)
    }

    func testMoveToFinalIndex() {
        var s = TabStrip(ids: [a, b, c], selected: b)
        s.move(a, to: 2)
        XCTAssertEqual(s.ids, [b, c, a])
        s.move(c, to: 0)
        XCTAssertEqual(s.ids, [c, b, a])
        XCTAssertEqual(s.selected, b)
    }

    func testNeighborWraps() {
        let s = TabStrip(ids: [a, b, c], selected: a)
        XCTAssertEqual(s.neighbor(of: c, offset: 1), a)
        XCTAssertEqual(s.neighbor(of: a, offset: -1), c)
        XCTAssertEqual(TabStrip(ids: [a]).neighbor(of: a, offset: 1), a)
    }

    func testShortcutIndices() {
        let s = TabStrip(ids: [a, b, c], selected: a)
        XCTAssertEqual(s.id(forShortcut: 1), a)
        XCTAssertEqual(s.id(forShortcut: 3), c)
        XCTAssertNil(s.id(forShortcut: 5))
        XCTAssertEqual(s.id(forShortcut: 9), c)
        XCTAssertNil(s.id(forShortcut: 0))
    }

    func testTransferBetweenStrips() {
        var strip1 = TabStrip(ids: [a, b], selected: a)
        var strip2 = TabStrip(ids: [c])
        strip1.remove(a)
        strip2.insert(a, at: 1)
        XCTAssertEqual(strip1.selected, b)
        XCTAssertEqual(strip2.ids, [c, a])
        XCTAssertEqual(strip2.selected, a)
    }

    func testRightOfAndOthers() {
        let s = TabStrip(ids: [a, b, c], selected: a)
        XCTAssertEqual(s.ids(rightOf: b), [c])
        XCTAssertEqual(s.ids(otherThan: b), [a, c])
    }
}
