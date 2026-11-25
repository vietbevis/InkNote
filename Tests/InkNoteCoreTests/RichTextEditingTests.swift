import AppKit
import XCTest
@testable import InkNoteCore

/// Chạy mọi thao tác định dạng trên một NSTextView thật, với delegate đọc lại hộp đang soạn trong `textDidChange`
/// đúng như PageCanvasView/WhiteboardView (`syncTextBox`). Bản trước truyền hộp bằng `inout` vào thuộc tính của canvas
/// → lần đọc trong `textDidChange` chồng lên lần ghi → app crash (lỗi exclusivity) ở mọi nút B/I/U/cỡ/màu/căn lề.
@MainActor
final class RichTextEditingTests: XCTestCase {
    /// Giống canvas: giữ hộp đang soạn và đọc lại nó mỗi khi text view báo đổi.
    @MainActor final class Host: NSObject, NSTextViewDelegate {
        var box: TextContent
        let tv = RichTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let zoom: CGFloat
        var syncCount = 0

        init(_ box: TextContent, zoom: CGFloat) {
            self.box = box
            self.zoom = zoom
            super.init()
            RichTextEditing.configure(tv, content: box, zoom: zoom, paper: .white)
            tv.delegate = self
        }

        func textDidChange(_ notification: Notification) {
            _ = RichTextEditing.content(of: tv, box: box, zoom: zoom)   // đọc `box` như syncTextBox
            syncCount += 1
        }

        func apply(_ change: TextStyleChange) {
            box = RichTextEditing.apply(change, to: tv, box: box, zoom: zoom)
        }

        var current: TextContent { RichTextEditing.content(of: tv, box: box, zoom: zoom) }
    }

    private let red = RGBA(0.9, 0.1, 0.1)
    private let yellow = RGBA(1, 0.95, 0.6)
    private func sample() -> TextContent {
        TextContent(string: "Câu 1. Tính giá trị 👍", fontSize: 16, color: RGBA(0, 0, 0))
    }

    func testEveryChangeWithSelectionAtSeveralZooms() {
        for zoom: CGFloat in [1, 1.5, 0.37] {
            let h = Host(sample(), zoom: zoom)
            let sel = NSRange(location: 0, length: 6)   // "Câu 1."
            h.tv.setSelectedRange(sel)
            for change: TextStyleChange in [.bold, .italic, .underline, .fontSizeStep(1), .fontSize(24),
                                            .color(red), .align(.center), .highlight(yellow)] {
                h.apply(change)
            }
            let c = h.current
            XCTAssertEqual(c.string, sample().string, "zoom \(zoom)")
            let s = c.styles(in: sel)
            XCTAssertTrue(s.bold, "zoom \(zoom)")
            XCTAssertTrue(s.italic, "zoom \(zoom)")
            XCTAssertTrue(s.underline, "zoom \(zoom)")
            XCTAssertEqual(s.fontSize, 24, "zoom \(zoom)")
            XCTAssertEqual(s.color, red, "zoom \(zoom)")
            XCTAssertEqual(s.highlight, .uniform(yellow), "zoom \(zoom)")
            // Phần không bôi đen giữ kiểu cũ.
            let rest = c.styles(in: NSRange(location: 7, length: 4))
            XCTAssertFalse(rest.bold, "zoom \(zoom)")
            XCTAssertEqual(rest.fontSize, 16, "zoom \(zoom)")
            XCTAssertEqual(h.box.align, .center)
            XCTAssertEqual(rest.highlight, .off, "zoom \(zoom)")
            XCTAssertNil(h.box.fill)
            XCTAssertGreaterThan(h.syncCount, 0, "đường textDidChange (gọi lại canvas) phải được chạy")
        }
    }

    func testChangesWithoutSelectionAffectTypingOnly() {
        let h = Host(sample(), zoom: 1.5)
        h.tv.setSelectedRange(NSRange(location: (h.tv.string as NSString).length, length: 0))
        h.apply(.bold)
        h.apply(.fontSizeStep(1))
        h.apply(.color(red))
        h.tv.insertText("X", replacementRange: h.tv.selectedRange())
        let c = h.current
        let n = (c.string as NSString).length
        let typed = c.styles(in: NSRange(location: n - 1, length: 1))
        XCTAssertTrue(typed.bold)
        XCTAssertEqual(typed.fontSize, 18)
        XCTAssertEqual(typed.color, red)
        XCTAssertFalse(c.styles(in: NSRange(location: 0, length: 3)).bold, "chữ cũ không đổi")
    }

    func testToggleTwiceRestoresOriginal() {
        let h = Host(sample(), zoom: 1)
        h.tv.setSelectedRange(NSRange(location: 0, length: 6))
        h.apply(.bold)
        h.apply(.bold)
        XCTAssertEqual(h.current.normalized(), sample().normalized())
    }
    // MARK: Tô nền ở con trỏ (không bôi đen)

    private func caretAtEnd(_ h: Host) {
        h.tv.setSelectedRange(NSRange(location: (h.tv.string as NSString).length, length: 0))
    }

    private func typedStyle(_ h: Host) -> MixedTextStyle {
        h.tv.insertText("X", replacementRange: h.tv.selectedRange())
        let c = h.current
        return c.styles(in: NSRange(location: (c.string as NSString).length - 1, length: 1))
    }

    func testCaretHighlightTogglesOnAndShowsInToolbar() {
        let h = Host(sample(), zoom: 1.5)
        caretAtEnd(h)
        h.apply(.highlight(yellow))
        XCTAssertEqual(RichTextEditing.mixedStyle(of: h.tv, box: h.box, zoom: h.zoom).highlight, .uniform(yellow),
                       "thanh tuỳ chọn phải thấy màu tô của chữ gõ tiếp")
        XCTAssertEqual(typedStyle(h).highlight, .uniform(yellow))
    }

    func testCaretHighlightSecondPressTogglesOff() {
        let h = Host(sample(), zoom: 1.5)
        caretAtEnd(h)
        h.apply(.highlight(yellow))
        h.apply(.highlight(yellow))
        XCTAssertEqual(RichTextEditing.mixedStyle(of: h.tv, box: h.box, zoom: h.zoom).highlight, .off)
        XCTAssertEqual(typedStyle(h).highlight, .off)
    }

    func testCaretBoldKeepsHighlight() {
        let h = Host(sample(), zoom: 1)
        caretAtEnd(h)
        h.apply(.highlight(yellow))
        for change: TextStyleChange in [.bold, .italic, .underline, .fontSizeStep(1), .color(red)] { h.apply(change) }
        XCTAssertEqual(RichTextEditing.mixedStyle(of: h.tv, box: h.box, zoom: h.zoom).highlight, .uniform(yellow))
        let typed = typedStyle(h)
        XCTAssertTrue(typed.bold)
        XCTAssertEqual(typed.highlight, .uniform(yellow), "B/I/U/cỡ/màu ở con trỏ không được làm mất màu tô")
    }
}
