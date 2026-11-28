import XCTest
@testable import InkNoteCore

final class ScreenOverlayLayoutTests: XCTestCase {
    private func display(_ uuid: String, x: CGFloat = 0, y: CGFloat = 0,
                         w: CGFloat = 1440, h: CGFloat = 900) -> ScreenDisplay {
        ScreenDisplay(uuid: uuid, frame: CGRect(x: x, y: y, width: w, height: h))
    }

    private func page(size: CGSize = CGSize(width: 1440, height: 900)) -> Page {
        ScreenOverlayLayout.transparentPage(size: size)
    }

    func testUniqueUUIDsUnchanged() {
        XCTAssertEqual(ScreenOverlayLayout.keys(for: [display("A"), display("B", x: 1440)]), ["A", "B"])
    }

    func testDuplicateUUIDsGetPositionSuffix() {
        let keys = ScreenOverlayLayout.keys(for: [display("X", x: 1440), display("Y"), display("X")])
        XCTAssertEqual(keys, ["X#1", "Y", "X#0"])
    }

    func testNewDisplayGetsTransparentPage() {
        let plan = ScreenOverlayLayout.plan(displays: [display("A", w: 1512, h: 982)], map: [:], pages: [])
        XCTAssertEqual(plan.newPages.count, 1)
        let p = plan.newPages[0]
        XCTAssertEqual(p.size, CGSize(width: 1512, height: 982))
        XCTAssertEqual(p.background, .paper(.blank))
        XCTAssertEqual(p.paperColor.a, 0)
        XCTAssertEqual(plan.connected["A"], p.id)
        XCTAssertEqual(plan.map["A"], p.id)
        XCTAssertTrue(plan.resizes.isEmpty)
    }

    func testKnownDisplayKeepsPageAndResizes() {
        let p = page()
        let plan = ScreenOverlayLayout.plan(displays: [display("A", w: 1512, h: 982)], map: ["A": p.id], pages: [p])
        XCTAssertTrue(plan.newPages.isEmpty)
        XCTAssertEqual(plan.connected["A"], p.id)
        XCTAssertEqual(plan.resizes, [p.id: CGSize(width: 1512, height: 982)])
    }

    func testSameSizeNoResize() {
        let p = page()
        let plan = ScreenOverlayLayout.plan(displays: [display("A")], map: ["A": p.id], pages: [p])
        XCTAssertTrue(plan.resizes.isEmpty)
    }

    func testDisconnectedDisplayStaysInMap() {
        let p = page(), q = page()
        let plan = ScreenOverlayLayout.plan(displays: [display("A")], map: ["A": p.id, "B": q.id], pages: [p, q])
        XCTAssertEqual(plan.map["B"], q.id)
        XCTAssertEqual(plan.map["A"], p.id)
        XCTAssertEqual(plan.connected, ["A": p.id])
        XCTAssertTrue(plan.newPages.isEmpty)
    }

    func testMappingToMissingPageCreatesNewPage() {
        let ghost = UUID()
        let plan = ScreenOverlayLayout.plan(displays: [display("A")], map: ["A": ghost], pages: [])
        XCTAssertEqual(plan.newPages.count, 1)
        XCTAssertNotEqual(plan.connected["A"], ghost)
        XCTAssertEqual(plan.map["A"], plan.newPages[0].id)
    }
}
