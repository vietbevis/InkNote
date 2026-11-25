import AppKit
import XCTest
@testable import InkNoteCore

/// Tay nắm đổi cỡ của ô đang soạn, chạy trên cây view thật trong cửa sổ offscreen: sự kiện chuột đi qua
/// `NSWindow.sendEvent` như trong app (cửa sổ tự đổi first responder khi bấm).
@MainActor
final class TextResizeHandleTests: XCTestCase {
    /// Như PageCanvasView / WhiteboardView: nhận first responder, bấm chuột được ngay, mất focus = chốt chữ.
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
        let pointSize: CGFloat
        var resizes: () -> [CGRect]
        var ends: () -> Int
    }

    private let text = CGRect(x: 60, y: 50, width: 200, height: 40)
    private var keep: [AnyObject] = []

    /// `whiteboard`: ô soạn trong `TextEditingHostView` phóng theo camera; ngược lại nằm thẳng trong canvas
    /// có bounds phóng như trang sổ tay trong NSScrollView.
    private func rig(zoom: CGFloat, whiteboard: Bool) -> Rig {
        _ = NSApplication.shared
        let size = NSSize(width: 800, height: 600)
        let w = KeyWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let canvas = Canvas(frame: NSRect(origin: .zero, size: size))
        canvas.wantsLayer = true   // như app: cây view có layer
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
        RichTextEditing.configure(tv, content: TextContent(string: "Hello resize handle", fontSize: 16, color: .ink),
                                  zoom: 1, paper: .white)
        let handle = TextResizeHandleView()
        var resizes: [CGRect] = []
        var ends = 0
        handle.onResize = { f, _ in resizes.append(f) }
        handle.onEnd = { ends += 1 }
        tv.resizeHandle = handle
        RichTextEditing.layout(tv, textFrame: text, scale: 1, pointSize: ps)
        tv.delegate = canvas
        container.addSubview(tv)
        canvas.tv = tv
        w.orderFrontRegardless()
        XCTAssertTrue(w.makeFirstResponder(tv))
        tv.setSelectedRange(NSRange(location: 3, length: 4))
        keep.append(w)
        return Rig(window: w, canvas: canvas, container: container, tv: tv, handle: handle, pointSize: ps,
                   resizes: { resizes }, ends: { ends })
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

    /// Điểm trên phần tay nắm lấn ra ngoài khung soạn (2 pt màn hình ra ngoài góc).
    private func handlePoint(_ r: Rig) -> CGPoint {
        CGPoint(x: r.tv.frame.maxX + 2 * r.pointSize, y: r.tv.frame.maxY + 2 * r.pointSize)
    }

    private func checkDragResizesLive(zoom: CGFloat, whiteboard: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let r = rig(zoom: zoom, whiteboard: whiteboard)
        let label = "zoom \(zoom) \(whiteboard ? "whiteboard" : "notebook")"
        let start = windowPoint(r, handlePoint(r))
        XCTAssertTrue(hit(r, handlePoint(r)) === r.handle, "tay nắm nhận cú bấm, không phải canvas/text view (\(label))", file: file, line: line)

        send(r, .leftMouseDown, start)
        // Kéo 60×40 pt màn hình (cửa sổ y lên → trừ y để kéo xuống).
        send(r, .leftMouseDragged, NSPoint(x: start.x + 30, y: start.y - 20))
        let mid = RichTextEditing.textFrame(of: r.tv, scale: 1)
        send(r, .leftMouseDragged, NSPoint(x: start.x + 60, y: start.y - 40))
        let end = RichTextEditing.textFrame(of: r.tv, scale: 1)
        send(r, .leftMouseUp, NSPoint(x: start.x + 60, y: start.y - 40))

        XCTAssertTrue(r.canvas.tv === r.tv, "vẫn đang soạn, không chốt (\(label))", file: file, line: line)
        XCTAssertNotNil(r.tv.superview, file: file, line: line)
        XCTAssertTrue(r.window.firstResponder === r.tv, "text view giữ focus (\(label))", file: file, line: line)
        XCTAssertEqual(r.tv.selectedRange(), NSRange(location: 3, length: 4), "giữ vùng chọn (\(label))", file: file, line: line)
        XCTAssertEqual(r.canvas.downs, 0, "canvas không nhận mouseDown (\(label))", file: file, line: line)
        XCTAssertEqual(mid.width, text.width + 30 * r.pointSize, accuracy: 0.01, "khung đổi ngay khi kéo (\(label))", file: file, line: line)
        XCTAssertEqual(end.width, text.width + 60 * r.pointSize, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(end.height, text.height + 40 * r.pointSize, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(end.origin, text.origin, file: file, line: line)
        XCTAssertEqual(r.resizes().last, end, file: file, line: line)
        XCTAssertEqual(r.ends(), 1, file: file, line: line)
        // Tay nắm đi theo góc mới.
        XCTAssertTrue(hit(r, handlePoint(r)) === r.handle, file: file, line: line)
    }

    func testDragHandleWhileEditingNotebook() {
        for z: CGFloat in [1, 2, 0.5, 0.25] { checkDragResizesLive(zoom: z, whiteboard: false) }
    }

    func testDragHandleWhileEditingWhiteboard() {
        for z: CGFloat in [1, 2, 0.5, 0.25] { checkDragResizesLive(zoom: z, whiteboard: true) }
    }

    /// a93c61b: phần vùng bấm tay nắm nằm trong khung chữ vẫn thuộc về chữ (đặt con trỏ cuối dòng khi thu nhỏ).
    func testClicksInsideTextStillReachTheTextView() {
        for wb in [false, true] {
            for z: CGFloat in [1, 0.25] {
                let r = rig(zoom: z, whiteboard: wb)
                let inside = CGPoint(x: text.maxX - 1, y: text.maxY - 1)
                XCTAssertTrue(hit(r, inside) === r.tv, "zoom \(z) wb \(wb)")
                XCTAssertTrue(hit(r, CGPoint(x: text.midX, y: text.midY)) === r.tv)
                // Lề trong ngoài vùng tay nắm vẫn là text view.
                XCTAssertTrue(hit(r, CGPoint(x: r.tv.frame.minX + r.pointSize, y: r.tv.frame.minY + r.pointSize)) === r.tv)
            }
        }
    }

    /// Tay nắm vẽ (CAShapeLayer) phải nằm đúng chỗ vùng bấm — góc dưới-phải — cả sau khi bố cục lại lúc text view
    /// đã ở trong cây view (gõ chữ, kéo, đổi zoom). Khi đó cờ lật hình học nằm ở layer cha, không ở layer text view.
    func testDrawnHandleSitsOnTheHitZoneAfterRelayout() throws {
        for wb in [false, true] {
            for z: CGFloat in [1, 2, 0.5] {
                let r = rig(zoom: z, whiteboard: wb)
                r.window.displayIfNeeded()
                for step in 0..<2 {
                    if step == 1 {   // bố cục lại khi đã nằm trong cửa sổ (như gõ chữ / kéo tay nắm)
                        RichTextEditing.layout(r.tv, textFrame: text.insetBy(dx: 0, dy: -10), scale: 1, pointSize: r.pointSize)
                        r.window.displayIfNeeded()
                    }
                    let h = try XCTUnwrap(r.tv.layer?.sublayers?.first { $0.name == "inknote.handle" } as? CAShapeLayer)
                    let box = try XCTUnwrap(h.path?.boundingBox)
                    let root = try XCTUnwrap(r.canvas.layer)
                    let drawn = root.convert(CGPoint(x: box.midX, y: box.midY), from: h)
                    let corner = r.canvas.convert(CGPoint(x: r.tv.frame.maxX, y: r.tv.frame.maxY), from: r.container)
                    let label = "zoom \(z) wb \(wb) step \(step)"
                    XCTAssertEqual(drawn.x, corner.x, accuracy: 0.5, label)
                    XCTAssertEqual(drawn.y, corner.y, accuracy: 0.5, label)
                }
            }
        }
    }

    func testHandleFollowsTextViewInAndOutOfTheHierarchy() {
        let r = rig(zoom: 1, whiteboard: true)
        XCTAssertTrue(r.handle.superview === r.container)
        let subs = r.container.subviews
        XCTAssertGreaterThan(subs.firstIndex { $0 === r.handle }!, subs.firstIndex { $0 === r.tv }!, "tay nắm nằm trên text view")
        XCTAssertFalse(r.handle.acceptsFirstResponder)
        r.tv.removeFromSuperview()
        XCTAssertNil(r.handle.superview, "gỡ text view thì gỡ luôn tay nắm")
    }
}
