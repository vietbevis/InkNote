import XCTest
@testable import InkNoteCore

/// Thanh công cụ một hàng / hai hàng: chỉ phụ thuộc bề rộng có sẵn (không phụ thuộc công cụ đang chọn).
final class ToolbarLayoutTests: XCTestCase {
    func testEveryOptionsStateIsMeasured() {
        let sets = Set(ToolOptionsModel.allOptionSets)
        for tool in Tool.allCases {
            for sel in [false, true] {
                for text in [false, true] {
                    let s = ToolOptionSet(tool: tool, sections: ToolOptionsModel.sections(for: tool, hasSelection: sel, selectionHasText: text))
                    XCTAssertTrue(sets.contains(s), "\(tool) sel=\(sel) text=\(text)")
                }
            }
        }
        XCTAssertEqual(sets.count, ToolOptionsModel.allOptionSets.count, "không trùng lặp")
    }

    func testOneRowOnlyWhenToolsPlusWidestOptionsFit() {
        let need = ToolbarLayout.requiredWidth(tools: 210, widestOptions: 800)
        XCTAssertEqual(need, 210 + ToolbarLayout.spacing + 800 + 2 * ToolbarLayout.sideMargin)
        XCTAssertEqual(ToolbarLayout.rows(available: need, tools: 210, widestOptions: 800, current: nil), .one)
        XCTAssertEqual(ToolbarLayout.rows(available: need - 1, tools: 210, widestOptions: 800, current: nil), .two)
    }

    func testHysteresisAvoidsFlippingAtTheThreshold() {
        let need = ToolbarLayout.requiredWidth(tools: 210, widestOptions: 800)
        // Đang hai hàng: phải rộng hơn ngưỡng một khoảng trễ mới về một hàng.
        XCTAssertEqual(ToolbarLayout.rows(available: need + 1, tools: 210, widestOptions: 800, current: .two), .two)
        XCTAssertEqual(ToolbarLayout.rows(available: need + ToolbarLayout.hysteresis, tools: 210, widestOptions: 800, current: .two), .one)
        // Đang một hàng: giữ tới đúng ngưỡng, hẹp hơn là xuống hai hàng.
        XCTAssertEqual(ToolbarLayout.rows(available: need, tools: 210, widestOptions: 800, current: .one), .one)
        XCTAssertEqual(ToolbarLayout.rows(available: need - 0.5, tools: 210, widestOptions: 800, current: .one), .two)
        // Kéo qua lại quanh ngưỡng (± vài pt): không đổi qua đổi lại.
        var rows: ToolbarRows = .one
        var flips = 0
        for w in [need - 2, need + 2, need - 2, need + 2, need - 1, need + 3] {
            let r = ToolbarLayout.rows(available: w, tools: 210, widestOptions: 800, current: rows)
            if r != rows { flips += 1; rows = r }
        }
        XCTAssertEqual(flips, 1)
    }

    func testUnmeasuredFallsBackToTwoRows() {
        XCTAssertEqual(ToolbarLayout.rows(available: 4000, tools: 0, widestOptions: 0, current: nil), .two)
    }

    func testTopInsetPerMode() {
        XCTAssertEqual(ToolbarLayout.topInset(.two), 114)
        XCTAssertLessThan(ToolbarLayout.topInset(.one), ToolbarLayout.topInset(.two))
        // một hàng: lề trên 12 + viên 42 + khoảng thở 10
        XCTAssertEqual(ToolbarLayout.topInset(.one), 12 + ToolbarLayout.capsuleHeight + 10)
        XCTAssertEqual(ToolbarLayout.topInset(.two), 12 + 2 * ToolbarLayout.capsuleHeight + ToolbarLayout.spacing + 10)
    }
}
