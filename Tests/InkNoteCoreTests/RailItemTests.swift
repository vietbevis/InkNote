import XCTest
@testable import InkNoteCore

final class RailItemTests: XCTestCase {
    func testOrderTitlesAndTooltips() {
        XCTAssertEqual((RailItem.pens + RailItem.tools).map(\.title),
                       ["Bút máy", "Bút chì", "Bút dạ quang", "Nét đứt", "Bút bi", "Hình", "Tẩy", "Chọn (lasso)", "Chữ", "Cuộn"])
        XCTAssertEqual(RailItem.pen(.pencil).tooltip, "Bút chì")
        XCTAssertEqual(RailItem.tool(.eraser).tooltip, "Tẩy  E")
        XCTAssertEqual(RailItem.highlighter.tooltip, "Bút dạ quang  H")
    }
}
