import XCTest
@testable import InkNoteCore

/// Bố cục thanh nổi phía trên: chỉ còn viên tuỳ chọn, một hàng.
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

    func testTopInsetIsOneCapsule() {
        // Lề trên 12 + viên 42 + khoảng thở 10: thanh trên chỉ còn viên tuỳ chọn, luôn một hàng.
        XCTAssertEqual(ToolbarLayout.topInset, 12 + ToolbarLayout.capsuleHeight + 10)
    }
}
