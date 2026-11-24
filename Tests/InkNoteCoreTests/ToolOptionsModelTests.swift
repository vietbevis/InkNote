import XCTest
@testable import InkNoteCore

final class ToolOptionsModelTests: XCTestCase {
    func testPenShowsColorsWidthsPressure() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .pen, hasSelection: false), [.colors, .widths, .pressure])
        XCTAssertEqual(ToolOptionsModel.sections(for: .pen, hasSelection: true), [.colors, .widths, .pressure])
    }

    func testLassoDependsOnSelection() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .lasso, hasSelection: false), [.hint])
        XCTAssertEqual(ToolOptionsModel.sections(for: .lasso, hasSelection: true), [.recolor, .duplicate, .delete])
    }

    func testOtherTools() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .highlighter, hasSelection: false), [.colors, .widths, .straighten])
        XCTAssertEqual(ToolOptionsModel.sections(for: .eraser, hasSelection: false), [.eraserMode, .eraserSize])
        XCTAssertEqual(ToolOptionsModel.sections(for: .text, hasSelection: false), [.colors, .textSize])
        XCTAssertEqual(ToolOptionsModel.sections(for: .hand, hasSelection: true), [.hint])
    }

    func testWidthPresetsAndHints() {
        XCTAssertEqual(ToolOptionsModel.widths(for: .pen), [1.2, 2, 3.2, 5])
        XCTAssertEqual(ToolOptionsModel.widths(for: .highlighter), [8, 14, 22])
        XCTAssertEqual(ToolOptionsModel.widths(for: .eraser), [])
        XCTAssertNotNil(ToolOptionsModel.hint(for: .lasso))
        XCTAssertNotNil(ToolOptionsModel.hint(for: .hand))
        XCTAssertNil(ToolOptionsModel.hint(for: .pen))
    }
}
