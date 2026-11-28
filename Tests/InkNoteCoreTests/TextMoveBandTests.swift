import AppKit
import XCTest
@testable import InkNoteCore

/// Dải lề của ô đang soạn: kéo để dời ô, chạy trên cây view thật trong cửa sổ offscreen (sự kiện qua `NSWindow.sendEvent`).
@MainActor
final class TextMoveBandTests: XCTestCase {
    private final class Canvas: NSView, NSTextViewDelegate {
        var tv: RichTextView?
        var downs = 0
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { downs += 1 }
        func textDidEndEditing(_ notification: Notification) {
            tv?.removeFromSuperview()
            tv = nil
        }
    }

    private final class KeyWindow: NSWindow { override var canBecomeKey: Bool { true } }

    private struct Rig {
        let window: NSWindow
        let canvas: Canvas
        let container: NSView
        let tv: RichTextView
        let handle: TextResizeHandleView
        let band: TextMoveBandView
        let pointSize: CGFloat
        var moves: () -> [CGRect]
        var ends: () -> [Bool]
    }

    private let text = CGRect(x: 60, y: 50, width: 200, height: 40)
    private var keep: [AnyObject] = []

    private func rig(zoom: CGFloat, whiteboard: Bool) -> Rig {
        _ = NSApplication.shared
        let size = NSSize(width: 800, height: 600)
        let w = KeyWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let canvas = Canvas(frame: NSRect(origin: .zero, size: size))
        canvas.wantsLayer = true
        w.contentView = canvas
        let container: NSView
        if whiteboard {
            let host = TextEditingHostView(frame: canvas.bounds)
            host.showWorld(CGRect(x: 0, y: 0, width: size.width / zoom, height: size.height / zoom))
            canvas.addSubview(host)
            container = host
        } else {
            canvas.setBoundsSize(NSSize(width: size.width / zoom, height: size.height / zoom))
            container = canvas
        }
        let ps = 1 / zoom
        let tv = RichTextView(frame: .zero)
        RichTextEditing.configure(tv, content: TextContent(string: "Hello move band", fontSize: 16, color: .ink),
                                  zoom: 1, paper: .white)
        let handle = TextResizeHandleView()
        let band = TextMoveBandView()
        var moves: [CGRect] = []
        var ends: [Bool] = []
        band.onMove = { f, _ in moves.append(f) }
        band.onEnd = { ends.append($0) }
        tv.resizeHandle = handle
        tv.moveBand = band
        RichTextEditing.layout(tv, textFrame: text, scale: 1, pointSize: ps)
        tv.delegate = canvas
        container.addSubview(tv)
        canvas.tv = tv
        w.orderFrontRegardless()
        XCTAssertTrue(w.makeFirstResponder(tv))
        tv.setSelectedRange(NSRange(location: 3, length: 4))
        keep.append(w)
        return Rig(window: w, canvas: canvas, container: container, tv: tv, handle: handle, band: band, pointSize: ps,
                   moves: { moves }, ends: { ends })
    }

    override func tearDown() {
        for case let w as NSWindow in keep { w.orderOut(nil) }
        keep.removeAll()
        super.tearDown()
    }

    private func windowPoint(_ r: Rig, _ p: CGPoint) -> NSPoint { r.container.convert(p, to: nil) }

    private func hit(_ r: Rig, _ p: CGPoint) -> NSView? {
        let content = r.window.contentView!
        return content.hitTest(content.superview!.convert(windowPoint(r, p), from: nil))
    }

    private func send(_ r: Rig, _ type: NSEvent.EventType, _ wp: NSPoint) {
        let e = NSEvent.mouseEvent(with: type, location: wp, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: r.window.windowNumber, context: nil, eventNumber: 0,
                                   clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        r.window.sendEvent(e)
    }

    /// Giữa dải lề trên của khung soạn.
    private func bandPoint(_ r: Rig) -> CGPoint {
        CGPoint(x: r.tv.frame.midX, y: r.tv.frame.minY + TextMetrics.boxPadding.height / 2)
    }

    func testHitTestingBandVsTextVsHandle() {
        let pad = TextMetrics.boxPadding
        let chrome = text.insetBy(dx: -pad.width, dy: -pad.height)
        for ps: CGFloat in [1, 2, 0.5, 0.25] {
            let label = "pointSize \(ps)"
            XCTAssertTrue(RichTextEditing.hitsBand(CGPoint(x: chrome.midX, y: chrome.minY + pad.height / 2), chrome: chrome, pointSize: ps), label)
            XCTAssertTrue(RichTextEditing.hitsBand(CGPoint(x: chrome.minX + 1, y: chrome.midY), chrome: chrome, pointSize: ps), label)
            XCTAssertFalse(RichTextEditing.hitsBand(CGPoint(x: text.midX, y: text.midY), chrome: chrome, pointSize: ps), "chữ: \(label)")
            XCTAssertFalse(RichTextEditing.hitsBand(CGPoint(x: chrome.minX - 3, y: chrome.midY), chrome: chrome, pointSize: ps), "ngoài khung: \(label)")
            // Góc dưới-phải thuộc tay nắm.
            let corner = CGPoint(x: chrome.maxX + 2 * ps, y: chrome.maxY + 2 * ps)
            XCTAssertFalse(RichTextEditing.hitsBand(corner, chrome: chrome, pointSize: ps), label)
            XCTAssertFalse(RichTextEditing.hitsBand(CGPoint(x: chrome.maxX - 1, y: chrome.maxY - 1), chrome: chrome, pointSize: ps),
                           "tay nắm ưu tiên: \(label)")
        }
    }

    func testBandRectsCoverOnlyMargin() {
        let o = RichTextEditing.padding(scale: 1)
        let chrome = CGRect(x: 0, y: 0, width: 220, height: 60)
        let rects = RichTextEditing.bandRects(chrome: chrome, padding: o)
        let text = chrome.insetBy(dx: o.width, dy: o.height)
        XCTAssertEqual(rects.reduce(0) { $0 + $1.width * $1.height }, chrome.width * chrome.height - text.width * text.height, accuracy: 0.01)
        XCTAssertTrue(rects.allSatisfy { !$0.intersects(text) || $0.intersection(text).isEmpty })
    }

    private func checkDragMoves(zoom: CGFloat, whiteboard: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let r = rig(zoom: zoom, whiteboard: whiteboard)
        let label = "zoom \(zoom) \(whiteboard ? "whiteboard" : "notebook")"
        XCTAssertTrue(hit(r, bandPoint(r)) === r.band, "dải lề nhận cú bấm (\(label))", file: file, line: line)
        XCTAssertTrue(hit(r, CGPoint(x: text.midX, y: text.midY)) === r.tv, "chữ vẫn là của text view (\(label))", file: file, line: line)
        let start = windowPoint(r, bandPoint(r))
        send(r, .leftMouseDown, start)
        send(r, .leftMouseDragged, NSPoint(x: start.x + 30, y: start.y - 20))   // cửa sổ y lên
        let mid = RichTextEditing.textFrame(of: r.tv, scale: 1)
        send(r, .leftMouseDragged, NSPoint(x: start.x + 60, y: start.y - 40))
        let end = RichTextEditing.textFrame(of: r.tv, scale: 1)
        send(r, .leftMouseUp, NSPoint(x: start.x + 60, y: start.y - 40))

        XCTAssertEqual(mid.origin.x, text.minX + 30 * r.pointSize, accuracy: 0.01, "đi theo chuột ngay khi kéo (\(label))", file: file, line: line)
        XCTAssertEqual(end.origin.x, text.minX + 60 * r.pointSize, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(end.origin.y, text.minY + 40 * r.pointSize, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(end.size, text.size, file: file, line: line)
        XCTAssertEqual(r.moves().last, end, file: file, line: line)
        XCTAssertEqual(r.ends(), [true], file: file, line: line)
        XCTAssertTrue(r.canvas.tv === r.tv, "vẫn đang soạn (\(label))", file: file, line: line)
        XCTAssertTrue(r.window.firstResponder === r.tv, "giữ focus (\(label))", file: file, line: line)
        XCTAssertEqual(r.tv.selectedRange(), NSRange(location: 3, length: 4), "giữ vùng chọn (\(label))", file: file, line: line)
        XCTAssertEqual(r.canvas.downs, 0, file: file, line: line)
        XCTAssertEqual(r.tv.string, "Hello move band", file: file, line: line)
        // Dải lề đi theo khung mới.
        XCTAssertTrue(hit(r, bandPoint(r)) === r.band, file: file, line: line)
    }

    func testDragBandMovesBoxNotebook() {
        for z: CGFloat in [1, 2, 0.5, 0.25] { checkDragMoves(zoom: z, whiteboard: false) }
    }

    func testDragBandMovesBoxWhiteboard() {
        for z: CGFloat in [1, 2, 0.5, 0.25] { checkDragMoves(zoom: z, whiteboard: true) }
    }

    func testClickWithoutMovementDoesNothing() {
        let r = rig(zoom: 1, whiteboard: false)
        let before = r.tv.frame
        let start = windowPoint(r, bandPoint(r))
        send(r, .leftMouseDown, start)
        send(r, .leftMouseUp, start)
        XCTAssertEqual(r.moves(), [])
        XCTAssertEqual(r.ends(), [false])
        XCTAssertEqual(r.tv.frame, before)
        XCTAssertTrue(r.canvas.tv === r.tv)
        XCTAssertTrue(r.window.firstResponder === r.tv)
        XCTAssertEqual(r.tv.selectedRange(), NSRange(location: 3, length: 4))
    }

    func testHandleKeepsPriorityOverBand() {
        let r = rig(zoom: 1, whiteboard: false)
        let corner = CGPoint(x: r.tv.frame.maxX - 2, y: r.tv.frame.maxY - 2)
        XCTAssertTrue(hit(r, corner) === r.handle)
        let subs = r.container.subviews
        XCTAssertGreaterThan(subs.firstIndex { $0 === r.handle }!, subs.firstIndex { $0 === r.band }!)
        XCTAssertGreaterThan(subs.firstIndex { $0 === r.band }!, subs.firstIndex { $0 === r.tv }!)
        r.tv.removeFromSuperview()
        XCTAssertNil(r.band.superview)
    }

    /// Chốt một lần sau khi dời: một bước hoàn tác, khung lệch đúng, hoàn tác về chỗ cũ.
    func testCommitAfterMoveIsOneUndoStep() throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        let pid = ed.notebook.pages[0].id
        let eid = UUID()
        let content = TextContent(string: "a", fontSize: 16, color: .ink)
        let f0 = CGRect(x: 10, y: 10, width: 100, height: 20)
        ed.commitText(on: pid, id: eid, content: content, frame: f0)
        let moved = f0.offsetBy(dx: 40, dy: 25)
        ed.commitText(on: pid, id: eid, content: content, frame: moved)
        XCTAssertEqual(ed.notebook.pages[0].elements[0].frame.origin, moved.origin)
        ed.undo()
        XCTAssertEqual(ed.notebook.pages[0].elements[0].frame.origin, f0.origin)
    }
}
