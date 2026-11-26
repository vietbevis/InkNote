import XCTest
@testable import InkNoteCore

final class NotebookViewPositionTests: XCTestCase {
    private func layout(_ n: Int) -> PageLayout {
        PageLayout(sizes: Array(repeating: CGSize(width: 595, height: 842), count: n))
    }

    func testRoundTripMidPage() {
        let l = layout(10)
        let origin = CGPoint(x: 12, y: l.frames[4].minY + 300)
        let pos = NotebookViewPosition(layout: l, visibleOrigin: origin, magnification: 1.5)
        XCTAssertEqual(pos.pageIndex, 4)
        XCTAssertEqual(pos.offsetInPage, 300, accuracy: 0.001)
        XCTAssertEqual(pos.magnification, 1.5)
        XCTAssertEqual(pos.visibleOrigin(in: l), origin)
    }

    func testRoundTripInGap() {
        let l = layout(10)
        let origin = CGPoint(x: 0, y: l.frames[5].minY - 10)
        let pos = NotebookViewPosition(layout: l, visibleOrigin: origin, magnification: 1)
        XCTAssertEqual(pos.visibleOrigin(in: l), origin)
    }

    func testClampsWhenPagesShrink() {
        let pos = NotebookViewPosition(pageIndex: 9, offsetInPage: 50, originX: 0, magnification: 1)
        let l = layout(3)
        XCTAssertEqual(pos.visibleOrigin(in: l).y, l.frames[2].minY + 50, accuracy: 0.001)
    }

    func testEmptyLayoutGivesZero() {
        let pos = NotebookViewPosition(pageIndex: 3, offsetInPage: 50, originX: 7, magnification: 1)
        XCTAssertEqual(pos.visibleOrigin(in: PageLayout(sizes: [])), .zero)
    }
}
