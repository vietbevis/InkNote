import XCTest
@testable import InkNoteCore

final class ToolOptionsModelTests: XCTestCase {
    func testPenShowsColorsWidthsPressure() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .pen, hasSelection: false), [.colors, .widths, .pressure, .stabilizer])
        XCTAssertEqual(ToolOptionsModel.sections(for: .pen, hasSelection: true), [.colors, .widths, .pressure, .stabilizer])
    }

    func testLassoDependsOnSelection() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .lasso, hasSelection: false), [.hint])
        XCTAssertEqual(ToolOptionsModel.sections(for: .lasso, hasSelection: true), [.recolor, .duplicate, .delete])
    }

    func testOtherTools() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .highlighter, hasSelection: false), [.colors, .widths, .straighten, .stabilizer])
        XCTAssertEqual(ToolOptionsModel.sections(for: .eraser, hasSelection: false), [.eraserMode, .eraserSize])
        XCTAssertEqual(ToolOptionsModel.sections(for: .text, hasSelection: false), [.colors, .textSize, .textStyle, .textHighlight, .textAlign])
        XCTAssertEqual(ToolOptionsModel.sections(for: .hand, hasSelection: true), [.hint])
    }

    func testTextToolSections() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .text, hasSelection: false),
                       [.colors, .textSize, .textStyle, .textHighlight, .textAlign])
    }

    func testLassoWithTextSelectionShowsTextControls() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .lasso, hasSelection: true, selectionHasText: true),
                       [.recolor, .textSize, .textStyle, .textHighlight, .textAlign, .duplicate, .delete])
        XCTAssertEqual(ToolOptionsModel.sections(for: .lasso, hasSelection: true, selectionHasText: false),
                       [.recolor, .duplicate, .delete])
        XCTAssertEqual(ToolOptionsModel.sections(for: .lasso, hasSelection: false, selectionHasText: true), [.hint])
    }

    func testNoDuplicateSectionsForAnyCombination() {
        for tool in Tool.allCases { for sel in [false, true] { for text in [false, true] {
            let secs = ToolOptionsModel.sections(for: tool, hasSelection: sel, selectionHasText: text)
            XCTAssertEqual(secs.count, Set(secs).count, "\(tool) \(sel) \(text)")
        } } }
    }

    func testWidthPresetsAndHints() {
        XCTAssertEqual(WidthSlot.slot(for: .pen, penStyle: .ballpoint), .pen(.ballpoint))
        XCTAssertEqual(WidthSlot.slot(for: .highlighter, penStyle: .ballpoint), .highlighter)
        XCTAssertNil(WidthSlot.slot(for: .eraser, penStyle: .ballpoint))
        XCTAssertNotNil(ToolOptionsModel.hint(for: .lasso))
        XCTAssertNotNil(ToolOptionsModel.hint(for: .hand))
        XCTAssertNil(ToolOptionsModel.hint(for: .pen))
    }

    func testInvariantsForEveryToolAndSelection() {
        let selectionActions: Set<ToolOptionSection> = [.recolor, .duplicate, .delete]
        for tool in Tool.allCases {
            for hasSelection in [false, true] {
                let secs = ToolOptionsModel.sections(for: tool, hasSelection: hasSelection)
                let ctx = "\(tool) hasSelection=\(hasSelection)"
                XCTAssertFalse(secs.isEmpty, "không có nhóm nào: \(ctx)")
                XCTAssertEqual(secs.count, Set(secs).count, "nhóm trùng: \(ctx)")
                XCTAssertEqual(secs.contains(.widths), (WidthSlot.slot(for: tool, penStyle: .ballpoint) != nil), "widths lệch: \(ctx)")
                if secs.contains(.hint) { XCTAssertFalse((ToolOptionsModel.hint(for: tool) ?? "").isEmpty, "hint rỗng: \(ctx)") }
                // Hành động trên vùng chọn chỉ xuất hiện với lasso khi đang có vùng chọn.
                let hasActions = !selectionActions.isDisjoint(with: secs)
                XCTAssertEqual(hasActions, tool == .lasso && hasSelection, ctx)
                if tool == .lasso { XCTAssertEqual(secs.contains(.hint), !hasSelection) }
            }
        }
    }
}
