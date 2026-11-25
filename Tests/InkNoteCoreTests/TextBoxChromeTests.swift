import AppKit
import XCTest
@testable import InkNoteCore

/// Lề trong của hộp chữ (khung đứt + tay nắm như ảnh) và đổi cỡ trực tiếp khi đang soạn.
@MainActor
final class TextBoxChromeTests: XCTestCase {
    private let pad = TextMetrics.boxPadding

    private func sample() -> TextContent {
        var tc = TextContent(string: "Câu 1. Tính giá trị của biểu thức 2x + 3 khi x = 2. Đáp án 👍", fontSize: 16, color: .ink)
        tc = tc.applying(.fontSize(24), to: NSRange(location: 0, length: 6))
        tc = tc.applying(.bold, to: NSRange(location: 0, length: 6))
        tc = tc.applying(.highlight(RGBA(1, 0.93, 0.55)), to: NSRange(location: 7, length: 12))
        return tc
    }

    // MARK: Pure geometry

    func testResizedFrameMath() {
        let o = CGRect(x: 10, y: 20, width: 200, height: 100)
        let from = CGPoint(x: 210, y: 120)
        XCTAssertEqual(TextContent.resizedFrame(original: o, dragFrom: from, to: CGPoint(x: 310, y: 200), contentHeight: { _ in 50 }),
                       CGRect(x: 10, y: 20, width: 300, height: 180))
        // Kéo nhỏ: cao không dưới chiều cao nội dung ở bề rộng mới.
        XCTAssertEqual(TextContent.resizedFrame(original: o, dragFrom: from, to: CGPoint(x: 110, y: 0), contentHeight: { 4000 / $0 }),
                       CGRect(x: 10, y: 20, width: 100, height: 40))
        // Bề rộng tối thiểu 24.
        XCTAssertEqual(TextContent.resizedFrame(original: o, dragFrom: from, to: CGPoint(x: -900, y: 120), contentHeight: { _ in 10 }).width, 24)
        // Bản tiện dụng dùng TextMetrics.contentHeight.
        let tc = sample()
        let f = tc.resizedFrame(original: o, dragFrom: from, to: CGPoint(x: 150, y: -500))
        XCTAssertEqual(f.height, TextMetrics.contentHeight(tc, width: 140), accuracy: 1e-9)
    }

    func testVisualBoundsIncludePaddingForEveryTextBox() {
        let frame = CGRect(x: 10, y: 10, width: 100, height: 40)
        var tc = TextContent(string: "a", fontSize: 16, color: .ink)
        XCTAssertEqual(PageElement(frame: frame, content: .text(tc)).visualBounds, frame.insetBy(dx: -pad.width, dy: -pad.height))
        tc.fill = RGBA(1, 0, 0)   // nền cũ (8×6) nằm trong lề
        XCTAssertEqual(PageElement(frame: frame, content: .text(tc)).visualBounds, frame.insetBy(dx: -pad.width, dy: -pad.height))
        XCTAssertEqual(PageElement(frame: frame, content: .image(asset: "x")).visualBounds, frame)
    }

    func testLassoBorderAndHandleUsePaddedRect() throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let ed = try NotebookEditor(id: try lib.createWhiteboard(title: "b"), library: lib)
        let pid = ed.notebook.pages[0].id
        let ci = CanvasInteraction(editor: ed, pageID: pid)
        ci.viewScale = 2
        let el = PageElement(frame: CGRect(x: 100, y: 100, width: 200, height: 60), content: .text(sample()))
        ed.mutatePage(pid) { $0.elements.append(el) }
        ed.tool = .lasso
        ed.select(on: pid, strokes: [], elements: [el.id])
        let b = try XCTUnwrap(ci.selectionDisplayBounds())
        XCTAssertEqual(b, el.visualBounds)
        let h = try XCTUnwrap(ci.resizeHandleRect(for: b))
        XCTAssertEqual(h.midX, b.maxX, accuracy: 1e-9); XCTAssertEqual(h.midY, b.maxY, accuracy: 1e-9)
        XCTAssertEqual(h.width, 5, accuracy: 1e-9, "10 pt trên màn hình ở zoom 2")
        // Kéo tay nắm: viền chọn đi theo khung mới (vẫn có lề).
        _ = ci.down(at: CGPoint(x: h.midX, y: h.midY), pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.dragged(to: CGPoint(x: h.midX + 50, y: h.midY + 40), pressure: 1)
        let live = try XCTUnwrap(ci.resizeOverride?.frame)
        XCTAssertEqual(ci.selectionDisplayBounds(), live.insetBy(dx: -pad.width, dy: -pad.height))
    }

    // MARK: Editing chrome on a real NSTextView

    func testEditorFrameIsTextFrameOutsetByPadding() {
        let tv = RichTextView(frame: .zero)
        RichTextEditing.configure(tv, content: sample(), zoom: 1.5, paper: .white)
        let text = CGRect(x: 40, y: 30, width: 300, height: 120)
        RichTextEditing.layout(tv, textFrame: text, scale: 1.5, pointSize: 1)
        XCTAssertEqual(tv.frame, text.insetBy(dx: -pad.width * 1.5, dy: -pad.height * 1.5))
        XCTAssertEqual(tv.textContainerInset, NSSize(width: pad.width * 1.5, height: pad.height * 1.5))
        XCTAssertEqual(RichTextEditing.textFrame(of: tv, scale: 1.5), text)
    }

    func testHandleHitTestIsScreenSized() {
        let chrome = CGRect(x: 0, y: 0, width: 200, height: 100)
        for ps: CGFloat in [1, 0.5, 2] {
            let h = RichTextEditing.handleRect(chrome: chrome, pointSize: ps)
            XCTAssertEqual(h.width, 10 * ps, accuracy: 1e-9)
            XCTAssertEqual(h.midX, 200, accuracy: 1e-9); XCTAssertEqual(h.midY, 100, accuracy: 1e-9)
            XCTAssertTrue(RichTextEditing.hitsHandle(CGPoint(x: 200 + 6 * ps, y: 100 - 6 * ps), chrome: chrome, pointSize: ps))
            XCTAssertFalse(RichTextEditing.hitsHandle(CGPoint(x: 200 - 20 * ps, y: 100 - 20 * ps), chrome: chrome, pointSize: ps))
        }
    }

    /// Thu nhỏ nhiều (< 0.6): tay nắm + vùng nới theo point màn hình lớn hơn lề trong (theo đơn vị trang) → vùng bấm
    /// không được phủ lên chữ cuối dòng; phần ngoài khung chữ vẫn bấm được.
    func testHandleHitZoneNeverCoversTheText() {
        let text = CGRect(x: 40, y: 30, width: 300, height: 120)
        let chrome = text.insetBy(dx: -pad.width, dy: -pad.height)
        for zoom: CGFloat in [0.25, 0.4, 0.6, 1, 2] {
            let ps = 1 / zoom
            let insideText = CGPoint(x: text.maxX - 0.5, y: text.maxY - 0.5)
            XCTAssertFalse(RichTextEditing.hitsHandle(insideText, chrome: chrome, pointSize: ps), "zoom \(zoom)")
            XCTAssertTrue(RichTextEditing.hitsHandle(CGPoint(x: chrome.maxX, y: chrome.maxY), chrome: chrome, pointSize: ps), "zoom \(zoom)")
            XCTAssertTrue(RichTextEditing.hitsHandle(CGPoint(x: chrome.maxX + 3 * ps, y: chrome.maxY + 3 * ps), chrome: chrome, pointSize: ps))
            XCTAssertTrue(RichTextEditing.hitsHandle(CGPoint(x: text.maxX + 0.5, y: text.maxY + 0.5), chrome: chrome, pointSize: ps)
                          || 9 * ps < pad.width, "zoom \(zoom): góc lề ngay ngoài chữ vẫn là tay nắm khi vùng nới chạm tới")
        }
    }

    /// Chữ đã chốt (CoreText) nằm đúng chỗ chữ đang soạn (NSTextView): so baseline và x đầu dòng của từng dòng.
    /// Bảng trắng soạn trong `TextEditingHostView` có bounds = vùng thế giới đang nhìn (phóng bằng bounds như
    /// NSScrollView của sổ tay) → NSTextView luôn bố cục ở cỡ chữ thật; phóng cỡ chữ theo zoom thì SF đổi
    /// độ rộng theo cỡ (optical size) và ngắt dòng khác hẳn khi chốt.
    func testCommittedTextLinesUpWithEditingGlyphs() {
        for (zoom, align) in [(CGFloat(1), TextAlign.left), (1.5, .center), (0.6, .right), (2.3, .left)] {
            var tc = sample()
            tc.align = align
            let width: CGFloat = 220
            let host = TextEditingHostView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            host.showWorld(CGRect(x: -30, y: -20, width: 800 / zoom, height: 600 / zoom))
            let tv = RichTextView(frame: .zero)
            host.addSubview(tv)
            RichTextEditing.configure(tv, content: tc, zoom: 1, paper: .white)
            let textFrame = CGRect(x: 50, y: 40, width: width, height: 200)
            RichTextEditing.layout(tv, textFrame: textFrame, scale: 1, pointSize: 1 / zoom)
            let lm = tv.layoutManager!
            lm.ensureLayout(for: tv.textContainer!)
            var editing: [CGPoint] = []
            var g = 0
            while g < lm.numberOfGlyphs {
                var range = NSRange()
                let frag = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: &range)
                let loc = lm.location(forGlyphAt: range.location)
                let o = tv.textContainerOrigin
                // Toạ độ thế giới (bounds của host) → toạ độ view trên màn hình.
                let world = CGPoint(x: tv.frame.minX + o.x + frag.minX + loc.x, y: tv.frame.minY + o.y + frag.minY + loc.y)
                editing.append(host.convert(world, to: nil))
                g = NSMaxRange(range)
            }
            let committed = TextMetrics.lineOrigins(tc, width: width).map {
                host.convert(CGPoint(x: textFrame.minX + $0.x, y: textFrame.minY + $0.y), to: nil)
            }
            XCTAssertEqual(editing.count, committed.count, "số dòng (zoom \(zoom))")
            XCTAssertGreaterThanOrEqual(committed.count, 3)
            for (e, c) in zip(editing, committed) {
                XCTAssertEqual(e.y, c.y, accuracy: 1, "baseline (zoom \(zoom), \(align))")
                XCTAssertEqual(e.x, c.x, accuracy: 1, "x đầu dòng (zoom \(zoom), \(align))")
            }
        }
    }

    func testEditingHostMapsWorldAndPassesClicksThrough() {
        let canvas = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let host = TextEditingHostView(frame: canvas.bounds)
        canvas.addSubview(host)
        host.showWorld(CGRect(x: 100, y: 50, width: 200, height: 150))   // zoom 2
        XCTAssertEqual(host.convert(CGPoint(x: 150, y: 100), to: canvas), CGPoint(x: 100, y: 100))
        let tv = RichTextView(frame: CGRect(x: 120, y: 60, width: 50, height: 30))
        host.addSubview(tv)
        XCTAssertNil(host.hitTest(CGPoint(x: 390, y: 290)), "ngoài ô soạn: sự kiện đi xuống canvas")
        XCTAssertTrue(host.hitTest(CGPoint(x: 60, y: 30)) === tv)
    }

    func testMeasuredHeightMatchesCoreText() {
        let tc = sample()
        let tv = RichTextView(frame: .zero)
        RichTextEditing.configure(tv, content: tc, zoom: 1, paper: .white)
        RichTextEditing.layout(tv, textFrame: CGRect(x: 0, y: 0, width: 220, height: 20), scale: 1, pointSize: 1)
        XCTAssertEqual(RichTextEditing.measuredContentHeight(tv, scale: 1), TextMetrics.contentHeight(tc, width: 220), accuracy: 2)
    }

    /// Kéo tay nắm khi đang soạn: chỉ đổi khung (không chốt, không phát textDidChange), cao kẹp theo nội dung.
    func testLiveResizeWhileEditing() {
        let h = RichTextEditingTests.Host(sample(), zoom: 1)
        h.tv.setSelectedRange(NSRange(location: 3, length: 4))
        let start = CGRect(x: 20, y: 20, width: 300, height: 200)
        RichTextEditing.layout(h.tv, textFrame: start, scale: 1, pointSize: 1)
        let chrome = h.tv.frame
        let from = CGPoint(x: chrome.maxX, y: chrome.maxY)
        let syncs = h.syncCount
        let r1 = RichTextEditing.liveResize(h.tv, original: start, dragFrom: from, to: CGPoint(x: from.x - 150, y: from.y - 400),
                                            scale: 1, pointSize: 1)
        XCTAssertEqual(r1.width, 150, accuracy: 1e-9)
        XCTAssertEqual(r1.height, RichTextEditing.measuredContentHeight(h.tv, scale: 1), accuracy: 1e-9)
        XCTAssertEqual(RichTextEditing.textFrame(of: h.tv, scale: 1), r1)
        let r2 = RichTextEditing.liveResize(h.tv, original: start, dragFrom: from, to: CGPoint(x: from.x + 100, y: from.y + 60),
                                            scale: 1, pointSize: 1)
        XCTAssertEqual(r2, CGRect(x: 20, y: 20, width: 400, height: 260))
        XCTAssertEqual(h.syncCount, syncs, "đổi khung không phải sửa chữ")
        XCTAssertEqual(h.tv.selectedRange(), NSRange(location: 3, length: 4), "vẫn đang soạn, giữ vùng chọn")
        XCTAssertEqual(h.current.string, sample().string)
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }
