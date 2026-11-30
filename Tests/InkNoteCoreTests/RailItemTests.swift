import XCTest
@testable import InkNoteCore

final class RailItemTests: XCTestCase {
    func testOrderTitlesAndTooltips() {
        XCTAssertEqual((RailItem.pens + RailItem.tools).map(\.title),
                       ["Bút máy", "Bút chì", "Bút dạ quang", "Nét đứt", "Bút bi", "Hình", "Tẩy", "Chọn (lasso)", "Chữ", "Cuộn"])
        XCTAssertEqual(RailItem.tool(.eraser).tooltip, "Tẩy  E")
        XCTAssertEqual(RailItem.highlighter.tooltip, "Bút dạ quang  H")
    }

    func testPenStyleKeys() {
        XCTAssertEqual(PenStyle.ballpoint.key, "b")
        XCTAssertEqual(PenStyle.pencil.key, "c")
        XCTAssertEqual(PenStyle.fountain.key, "m")
        XCTAssertEqual(PenStyle.dashed.key, "n")
    }

    func testPenShortcutsAndTooltips() {
        XCTAssertEqual(RailItem.pen(.ballpoint).shortcut, "b")
        XCTAssertEqual(RailItem.pen(.pencil).shortcut, "c")
        XCTAssertEqual(RailItem.pen(.fountain).shortcut, "m")
        XCTAssertEqual(RailItem.pen(.dashed).shortcut, "n")
        XCTAssertEqual(RailItem.pen(.ballpoint).tooltip, "Bút bi  B")
        XCTAssertEqual(RailItem.pen(.pencil).tooltip, "Bút chì  C")
        XCTAssertEqual(RailItem.pen(.fountain).tooltip, "Bút máy  M")
        XCTAssertEqual(RailItem.pen(.dashed).tooltip, "Nét đứt  N")
    }

    /// Mọi phím một ký tự của công cụ và kiểu bút phải khác nhau (một phím không thể chọn hai thứ).
    func testKeysUniqueAcrossToolsAndPenStyles() {
        let keys = Tool.allCases.map(\.key) + PenStyle.allCases.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count, "Phím trùng: \(keys)")
        XCTAssertTrue(keys.allSatisfy { $0.count == 1 && $0 == $0.lowercased() })
    }

    /// Mọi nút trên thanh dọc đều có phím tắt riêng.
    func testEveryRailItemHasDistinctShortcut() {
        let shortcuts = (RailItem.pens + RailItem.tools).compactMap(\.shortcut)
        XCTAssertEqual(shortcuts.count, RailItem.pens.count + RailItem.tools.count)
        XCTAssertEqual(Set(shortcuts).count, shortcuts.count)
    }
}
