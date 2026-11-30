import AppKit
import XCTest
@testable import InkNoteCore

@MainActor
final class RecordingHost: PageCanvasHost {
    let pageID: UUID
    var rects: [CGRect?] = []
    init(_ id: UUID) { pageID = id }
    func setNeedsRedraw(_ rect: CGRect?) { rects.append(rect) }
    func commitTextEditing() {}
    func toolChanged() {}
}

@MainActor
final class CanvasInteractionTests: XCTestCase {
    private var lib: LibraryStore!

    override func setUp() async throws {
        lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
    }

    private func board() throws -> (NotebookEditor, UUID, CanvasInteraction) {
        let id = try lib.createWhiteboard(title: "b")
        let ed = try NotebookEditor(id: id, library: lib)
        let pid = ed.notebook.pages[0].id
        return (ed, pid, CanvasInteraction(editor: ed, pageID: pid))
    }

    private func drag(_ ci: CanvasInteraction, from a: CGPoint, to b: CGPoint, steps: Int = 20,
                      mods: NSEvent.ModifierFlags = [], tool: Tool? = nil) {
        _ = ci.down(at: a, pressure: 1, modifiers: mods, clickCount: 1, tool: tool)
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            _ = ci.dragged(to: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), pressure: 1)
        }
        _ = ci.up(at: b, modifiers: mods)
    }

    private func undoDepth(_ ed: NotebookEditor) -> Int {
        var n = 0
        while ed.canUndo { ed.undo(); n += 1 }
        for _ in 0..<n { ed.redo() }
        return n
    }

    func testPenDragAddsOneStroke() throws {
        let (ed, pid, ci) = try board()
        ed.tool = .pen
        _ = ci.down(at: CGPoint(x: 100, y: 100), pressure: 1, modifiers: [], clickCount: 1)
        XCTAssertTrue(ci.isBusy)
        XCTAssertNotNil(ci.live)
        var dirty = CGRect.null
        for i in 1...20 {
            let p = CGPoint(x: 100 + CGFloat(i) * 5, y: 100 + CGFloat(i % 3))
            let r = ci.dragged(to: p, pressure: 1)
            XCTAssertNotNil(r)
            XCTAssertTrue(r!.contains(p), "dirty rect covers the new segment")
            dirty = dirty.union(r!)
        }
        XCTAssertNotNil(ci.up(at: CGPoint(x: 200, y: 100), modifiers: []))
        XCTAssertFalse(ci.isBusy)
        XCTAssertNil(ci.live)
        XCTAssertEqual(ed.page(pid)?.strokes.count, 1)
        XCTAssertEqual(ed.page(pid)?.strokes.first?.color, ed.penColor)
        XCTAssertEqual(undoDepth(ed), 1)
    }

    func testLiveStyleAppliesToPenNotHighlighter() throws {
        let (ed, pid, ci) = try board()
        ed.penStyle = .dashed
        ed.tool = .pen
        drag(ci, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 120))
        ed.tool = .highlighter
        drag(ci, from: CGPoint(x: 100, y: 200), to: CGPoint(x: 200, y: 220))
        let strokes = try XCTUnwrap(ed.page(pid)?.strokes)
        XCTAssertEqual(strokes.count, 2)
        XCTAssertEqual(strokes[0].style, .dashed)
        XCTAssertEqual(strokes[1].kind, .highlighter)
        XCTAssertEqual(strokes[1].style, .ballpoint)
    }

    func testHighlighterShiftMakesStraightLine() throws {
        let (ed, pid, ci) = try board()
        ed.tool = .highlighter
        ed.straightHighlighter = false
        drag(ci, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 200, y: 30), mods: [.shift])
        let s = try XCTUnwrap(ed.page(pid)?.strokes.first)
        XCTAssertEqual(s.kind, .highlighter)
        XCTAssertEqual(s.points.count, 2)
    }

    func testEraserGestureIsOneUndoStep() throws {
        let (ed, pid, ci) = try board()
        for i in 0..<10 { ed.addStroke(Fixtures.line(from: 0, to: 300, y: CGFloat(i) * 20, n: 30), to: pid) }
        let before = undoDepth(ed)
        let rev = ed.revision(of: pid)
        ed.tool = .eraser
        ed.eraserMode = .stroke
        _ = ci.down(at: CGPoint(x: 150, y: -10), pressure: 1, modifiers: [], clickCount: 1)
        var sawContentRevision = false
        for i in 1...20 {
            _ = ci.dragged(to: CGPoint(x: 150, y: CGFloat(i) * 10), pressure: 1)
            if ed.revision(of: pid) > rev { sawContentRevision = true }
        }
        _ = ci.up(at: CGPoint(x: 150, y: 200), modifiers: [])
        XCTAssertTrue(sawContentRevision, "erase samples bump the page revision (tile staleness)")
        XCTAssertEqual(ed.page(pid)?.strokes.count, 0)
        XCTAssertEqual(undoDepth(ed), before + 1)
        ed.undo()
        XCTAssertEqual(ed.page(pid)?.strokes.count, 10)
    }

    func testLassoSelectsAndMoves() throws {
        let (ed, pid, ci) = try board()
        let target = Fixtures.line(from: 100, to: 140, y: 100)
        let other = Fixtures.line(from: 500, to: 540, y: 500)
        ed.addStroke(target, to: pid)
        ed.addStroke(other, to: pid)
        ed.tool = .lasso
        // Vòng lasso quanh nét đầu.
        let ring = (0...24).map { i -> CGPoint in
            let a = CGFloat(i) / 24 * 2 * .pi
            return CGPoint(x: 120 + cos(a) * 60, y: 100 + sin(a) * 40)
        }
        _ = ci.down(at: ring[0], pressure: 1, modifiers: [], clickCount: 1)
        for p in ring.dropFirst() { _ = ci.dragged(to: p, pressure: 1) }
        XCTAssertEqual(ci.lassoPath.count, ring.count)
        _ = ci.up(at: ring.last!, modifiers: [])
        XCTAssertTrue(ci.lassoPath.isEmpty)
        XCTAssertEqual(ed.selection?.strokeIDs, [target.id])
        // Kéo bên trong vùng chọn → dịch chuyển.
        _ = ci.down(at: CGPoint(x: 120, y: 100), pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.dragged(to: CGPoint(x: 150, y: 140), pressure: 1)
        XCTAssertEqual(ci.moveOffset, CGSize(width: 30, height: 40))
        _ = ci.up(at: CGPoint(x: 150, y: 140), modifiers: [])
        XCTAssertEqual(ci.moveOffset, .zero)
        let moved = try XCTUnwrap(ed.page(pid)?.strokes.first { ed.selection?.strokeIDs.contains($0.id) == true })
        XCTAssertEqual(moved.points.first!.x, 130, accuracy: 1e-9)
        XCTAssertEqual(moved.points.first!.y, 140, accuracy: 1e-9)
        XCTAssertTrue(ed.page(pid)!.strokes.contains { $0.id == other.id })
    }

    // MARK: Lasso: nhấp để chọn, kéo để vẽ vòng

    private func ring(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat) -> [CGPoint] {
        (0...24).map { i -> CGPoint in
            let a = CGFloat(i) / 24 * 2 * .pi
            return CGPoint(x: cx + cos(a) * rx, y: cy + sin(a) * ry)
        }
    }

    private func lassoRing(_ ci: CanvasInteraction, _ pts: [CGPoint]) {
        _ = ci.down(at: pts[0], pressure: 1, modifiers: [], clickCount: 1)
        for p in pts.dropFirst() { _ = ci.dragged(to: p, pressure: 1) }
        _ = ci.up(at: pts.last!, modifiers: [])
    }

    func testPressDragOnUnselectedImageDrawsLassoOverStrokesNotImage() throws {
        let (ed, pid, ci) = try board()
        let img = PageElement(frame: CGRect(x: 0, y: 0, width: 800, height: 600), content: .image(asset: "x.png"))
        ed.mutatePage(pid) { $0.elements.append(img) }
        let s = Fixtures.line(from: 380, to: 420, y: 300)
        ed.addStroke(s, to: pid)
        ed.tool = .lasso
        let r = ring(cx: 400, cy: 300, rx: 60, ry: 40)
        _ = ci.down(at: r[0], pressure: 1, modifiers: [], clickCount: 1)
        XCTAssertEqual(ci.phase, .lasso)
        for p in r.dropFirst() { _ = ci.dragged(to: p, pressure: 1) }
        _ = ci.up(at: r.last!, modifiers: [])
        XCTAssertEqual(ed.selection?.strokeIDs, [s.id])
        XCTAssertEqual(ed.selection?.elementIDs, [])
        XCTAssertEqual(ed.page(pid)?.elements.first?.frame, img.frame)
    }

    func testClickSelectsImageThenDragMovesIt() throws {
        let (ed, pid, ci) = try board()
        let img = PageElement(frame: CGRect(x: 0, y: 0, width: 200, height: 100), content: .image(asset: "x.png"))
        ed.mutatePage(pid) { $0.elements.append(img) }
        ed.tool = .lasso
        let c = CGPoint(x: 100, y: 50)
        _ = ci.down(at: c, pressure: 1, modifiers: [], clickCount: 1)
        XCTAssertEqual(ci.phase, .lasso)
        _ = ci.up(at: c, modifiers: [])
        XCTAssertEqual(ed.selection?.elementIDs, [img.id])
        drag(ci, from: c, to: CGPoint(x: 130, y: 90))
        let f = try XCTUnwrap(ed.page(pid)?.elements.first?.frame)
        XCTAssertEqual(f.minX, 30, accuracy: 1e-6)
        XCTAssertEqual(f.minY, 40, accuracy: 1e-6)
    }

    func testClickOnEmptySpaceClearsSelection() throws {
        let (ed, pid, ci) = try board()
        let img = PageElement(frame: CGRect(x: 0, y: 0, width: 200, height: 100), content: .image(asset: "x.png"))
        ed.mutatePage(pid) { $0.elements.append(img) }
        ed.tool = .lasso
        ed.select(on: pid, strokes: [], elements: [img.id])
        let e = CGPoint(x: 900, y: 900)
        _ = ci.down(at: e, pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.up(at: e, modifiers: [])
        XCTAssertNil(ed.selection)
    }

    func testLassoEnclosingMostOfSmallImageSelectsIt() throws {
        let (ed, pid, ci) = try board()
        let small = PageElement(frame: CGRect(x: 0, y: 0, width: 100, height: 60), content: .image(asset: "x.png"))
        let far = PageElement(frame: CGRect(x: 90, y: 0, width: 400, height: 60), content: .image(asset: "y.png"))
        ed.mutatePage(pid) { $0.elements.append(contentsOf: [small, far]) }
        ed.tool = .lasso
        lassoRing(ci, ring(cx: 50, cy: 30, rx: 90, ry: 60))
        XCTAssertEqual(ed.selection?.elementIDs, [small.id])
    }

    func testDoubleClickFlowOnTextBoxBeginsEditing() throws {
        let (ed, pid, ci) = try board()
        let tc = TextContent(string: "xin chào", fontSize: 16, color: .ink)
        let el = PageElement(frame: CGRect(x: -50, y: -50, width: 100, height: 30), content: .text(tc))
        ed.mutatePage(pid) { $0.elements.append(el) }
        var calls = 0
        ci.onBeginTextEditing = { _, _ in calls += 1 }
        ed.tool = .lasso
        let p = CGPoint(x: -40, y: -40)
        _ = ci.down(at: p, pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.up(at: p, modifiers: [])
        XCTAssertEqual(ed.selection?.elementIDs, [el.id])
        XCTAssertEqual(calls, 0)
        _ = ci.down(at: p, pressure: 1, modifiers: [], clickCount: 2)
        XCTAssertEqual(calls, 1)
        _ = ci.up(at: p, modifiers: [])
    }

    func testLiveScaleBoxEqualsCommittedBox() throws {
        for factor: CGFloat in [1.5, 0.5] {
            let (ed, pid, ci) = try board()
            let pen = Stroke(kind: .pen, color: .ink, width: 4,
                             points: (0..<10).map { InkPoint(x: -300 + CGFloat($0) * 9, y: -250 + 5 * CGFloat($0 % 3), pressure: 0.5) })
            let hl = Stroke(kind: .highlighter, color: .ink, width: 16,
                            points: (0..<6).map { InkPoint(x: -290 + CGFloat($0) * 14, y: -200, pressure: 0.5) })
            ed.addStroke(pen, to: pid)
            ed.addStroke(hl, to: pid)
            let img = PageElement(frame: CGRect(x: -280, y: -150, width: 160, height: 100), content: .image(asset: "x.png"))
            let text = PageElement(frame: CGRect(x: -300, y: -30, width: 200, height: 60),
                                   content: .text(TextContent(string: "Hộp chữ dài để thử", fontSize: 18, color: .ink)))
            ed.mutatePage(pid) { $0.elements.append(img); $0.elements.append(text) }
            ed.tool = .lasso
            ed.select(on: pid, strokes: [pen.id, hl.id], elements: [img.id, text.id])
            let vb = try XCTUnwrap(ed.selectionVisualBounds())
            let b = try XCTUnwrap(ci.selectionDisplayBounds())
            let h = try XCTUnwrap(ci.scaleHandleRects(for: b)?[.bottomRight])
            _ = ci.down(at: CGPoint(x: h.midX, y: h.midY), pressure: 1, modifiers: [], clickCount: 1)
            let start = CGPoint(x: h.midX, y: h.midY)
            let target = CGPoint(x: vb.minX + (start.x - vb.minX) * factor, y: vb.minY + (start.y - vb.minY) * factor)
            _ = ci.dragged(to: target, pressure: 1)
            let live = try XCTUnwrap(ci.selectionDisplayBounds())
            XCTAssertEqual(try XCTUnwrap(ci.selectionScale).factor, factor, accuracy: 1e-6)
            _ = ci.up(at: target, modifiers: [])
            let done = try XCTUnwrap(ci.selectionDisplayBounds())
            XCTAssertEqual(live.minX, done.minX, accuracy: 0.01, "factor \(factor)")
            XCTAssertEqual(live.minY, done.minY, accuracy: 0.01, "factor \(factor)")
            XCTAssertEqual(live.width, done.width, accuracy: 0.01, "factor \(factor)")
            XCTAssertEqual(live.height, done.height, accuracy: 0.01, "factor \(factor)")
        }
    }

    func testSingleImageScalesProportionallyFromCornerHandle() throws {
        let (ed, pid, ci) = try board()
        let el = PageElement(frame: CGRect(x: -400, y: -300, width: 200, height: 100), content: .image(asset: "x.png"))
        ed.mutatePage(pid) { $0.elements.append(el) }
        ed.tool = .lasso
        ed.select(on: pid, strokes: [], elements: [el.id])
        XCTAssertNil(ci.resizeHandleRect(for: ed.selectionBounds()!))
        let b = try XCTUnwrap(ci.selectionDisplayBounds())
        let h = try XCTUnwrap(ci.scaleHandleRects(for: b)?[.bottomRight])
        let start = CGPoint(x: h.midX, y: h.midY)
        _ = ci.down(at: start, pressure: 1, modifiers: [], clickCount: 1)
        // Chiếu lên đường chéo: kéo ngang +100 trên đường chéo dài ~223.6 → hệ số ~1.4.
        _ = ci.dragged(to: CGPoint(x: start.x + 100, y: start.y), pressure: 1)
        XCTAssertNotNil(ci.selectionScale)
        _ = ci.up(at: CGPoint(x: start.x + 100, y: start.y), modifiers: [])
        let f = try XCTUnwrap(ed.page(pid)?.elements.first?.frame)
        XCTAssertEqual(f.minX, -400, accuracy: 1e-6)
        XCTAssertEqual(f.minY, -300, accuracy: 1e-6)
        XCTAssertEqual(f.width / f.height, 2, accuracy: 1e-6)
        XCTAssertGreaterThan(f.width, 200)
    }

    private func textBoard(frame: CGRect, string: String = "xin chào") throws -> (NotebookEditor, UUID, CanvasInteraction, PageElement, CGPoint) {
        let (ed, pid, ci) = try board()
        let el = PageElement(frame: frame, content: .text(TextContent(string: string, fontSize: 16, color: .ink)))
        ed.mutatePage(pid) { $0.elements.append(el) }
        ed.tool = .lasso
        ed.select(on: pid, strokes: [], elements: [el.id])
        let b = try XCTUnwrap(ci.selectionDisplayBounds())
        let h = try XCTUnwrap(ci.resizeHandleRect(for: b))
        return (ed, pid, ci, el, CGPoint(x: h.midX, y: h.midY))
    }

    func testResizeTextChangesWidthAndHeight() throws {
        let (ed, pid, ci, el, start) = try textBoard(frame: CGRect(x: -400, y: -300, width: 200, height: 100))
        _ = ci.down(at: start, pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.dragged(to: CGPoint(x: start.x + 100, y: start.y + 80), pressure: 1)
        _ = ci.up(at: CGPoint(x: start.x + 100, y: start.y + 80), modifiers: [])
        let f = try XCTUnwrap(ed.page(pid)?.elements.first { $0.id == el.id }?.frame)
        XCTAssertEqual(f.width, 300, accuracy: 1e-9)
        XCTAssertEqual(f.height, 180, accuracy: 1e-9)
        XCTAssertEqual(f.origin, el.frame.origin)
    }

    func testResizeTextHeightClampedToContent() throws {
        let long = String(repeating: "một hai ba bốn năm sáu bảy tám chín mười ", count: 6)
        let (ed, pid, ci, el, start) = try textBoard(frame: CGRect(x: -400, y: -300, width: 200, height: 400), string: long)
        _ = ci.down(at: start, pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.dragged(to: CGPoint(x: start.x, y: start.y - 500), pressure: 1)
        _ = ci.up(at: CGPoint(x: start.x, y: start.y - 500), modifiers: [])
        let f = try XCTUnwrap(ed.page(pid)?.elements.first { $0.id == el.id }?.frame)
        guard case .text(let tc) = el.content else { return XCTFail() }
        XCTAssertEqual(f.height, TextMetrics.contentHeight(tc, width: f.width), accuracy: 1e-9)
        XCTAssertGreaterThan(f.height, 30)
    }

    func testUndoResizeRestoresFrame() throws {
        let (ed, pid, ci, el, start) = try textBoard(frame: CGRect(x: -400, y: -300, width: 200, height: 100))
        _ = ci.down(at: start, pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.dragged(to: CGPoint(x: start.x + 60, y: start.y + 40), pressure: 1)
        _ = ci.up(at: CGPoint(x: start.x + 60, y: start.y + 40), modifiers: [])
        XCTAssertNotEqual(ed.page(pid)?.elements.first?.frame, el.frame)
        ed.undo()
        XCTAssertEqual(ed.page(pid)?.elements.first, el)
    }

    func testCommitSameContentAfterNormalisationIsNoOp() throws {
        let (ed, pid, _) = try board()
        var tc = TextContent(string: "a👍b", fontSize: 16, color: .ink, bold: true)
        let id = UUID()
        let frame = CGRect(x: 0, y: 0, width: 200, height: 60)
        ed.commitText(on: pid, id: id, content: tc, frame: frame)
        ed.saveNow(sync: true)
        XCTAssertFalse(ed.isDirty)
        // Cùng nội dung nhưng ở dạng runs rời (như bridge đọc lại từ NSTextStorage).
        tc.runs = [TextRun(length: 1, style: tc.baseStyle), TextRun(length: 2, style: tc.baseStyle), TextRun(length: 1, style: tc.baseStyle)]
        let stored = try XCTUnwrap(ed.page(pid)?.elements.first?.frame)
        ed.commitText(on: pid, id: id, content: tc, frame: stored)
        XCTAssertFalse(ed.isDirty, "mở/đóng không sửa không được đánh dấu dirty")
        ed.undo()
        XCTAssertEqual(ed.page(pid)?.elements.count, 0, "chỉ có đúng một bước undo (lần thêm đầu)")
    }

    func testCommitKeepsTallerUserHeight() throws {
        let (ed, pid, _) = try board()
        let tc = TextContent(string: "ngắn", fontSize: 16, color: .ink)
        let id = UUID()
        ed.commitText(on: pid, id: id, content: tc, frame: CGRect(x: 0, y: 0, width: 200, height: 150))
        XCTAssertEqual(ed.page(pid)?.elements.first?.frame.height, 150)
        ed.commitText(on: pid, id: id, content: tc, frame: CGRect(x: 0, y: 0, width: 10, height: 5))
        let f = try XCTUnwrap(ed.page(pid)?.elements.first?.frame)
        XCTAssertEqual(f.width, 24)
        XCTAssertGreaterThanOrEqual(f.height, TextMetrics.contentHeight(tc, width: 24))
    }

    func testTextToolAsksViewToBeginEditing() throws {
        let (ed, pid, ci) = try board()
        let tc = TextContent(string: "xin chào", fontSize: 16, color: .ink)
        let el = PageElement(frame: CGRect(x: -50, y: -50, width: 100, height: 30), content: .text(tc))
        ed.mutatePage(pid) { $0.elements.append(el) }
        var calls: [(UUID?, CGPoint)] = []
        ci.onBeginTextEditing = { e, p in calls.append((e?.id, p)) }
        ed.tool = .text
        _ = ci.down(at: CGPoint(x: -40, y: -40), pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.down(at: CGPoint(x: 900, y: 900), pressure: 1, modifiers: [], clickCount: 1)
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].0, el.id)
        XCTAssertNil(calls[1].0)
        XCTAssertEqual(calls[1].1, CGPoint(x: 900, y: 900))
        XCTAssertFalse(ci.isBusy)
        // Lasso: nhấp đúp vào khung chữ đang chọn cũng mở soạn chữ.
        ed.tool = .lasso
        ed.select(on: pid, strokes: [], elements: [el.id])
        _ = ci.down(at: CGPoint(x: -40, y: -40), pressure: 1, modifiers: [], clickCount: 2)
        XCTAssertEqual(calls.count, 3)
        XCTAssertNil(ed.selection)
    }

    func testNegativeWorldCoordinatesWork() throws {
        let (ed, pid, ci) = try board()
        ed.tool = .pen
        drag(ci, from: CGPoint(x: -5000, y: -5000), to: CGPoint(x: -4900, y: -5000))
        let s = try XCTUnwrap(ed.page(pid)?.strokes.first)
        XCTAssertEqual(s.points.first!.x, -5000, accuracy: 0.5)
        XCTAssertEqual(s.points.first!.y, -5000, accuracy: 0.5)
        XCTAssertEqual(s.points.last!.x, -4900, accuracy: 0.5)
        XCTAssertTrue(s.bounds.contains(CGPoint(x: -4950, y: -5000)))
        // Tẩy và lasso hoạt động ở vùng âm (chỉ mục không gian).
        XCTAssertEqual(ed.strokeIndices(on: pid, in: CGRect(x: -5100, y: -5100, width: 300, height: 200)), [0])
    }

    func testHandToolIsIgnoredByInteraction() throws {
        let (ed, pid, ci) = try board()
        XCTAssertNil(ci.down(at: .zero, pressure: 1, modifiers: [], clickCount: 1, tool: .hand))
        XCTAssertFalse(ci.isBusy)
        XCTAssertEqual(ed.page(pid)?.strokes.count, 0)
    }

    func testViewScaleControlsMinimumPointDistance() throws {
        let (ed, pid, ci) = try board()
        ed.stabilizerLevel = 0   // test về khoảng cách tối thiểu giữa điểm thô, không phải bộ lọc
        ed.tool = .pen
        ci.viewScale = 0.05   // rất xa: 0.35 / 0.05 = 7 pt thế giới
        _ = ci.down(at: .zero, pressure: 1, modifiers: [], clickCount: 1)
        XCTAssertNil(ci.dragged(to: CGPoint(x: 3, y: 0), pressure: 1), "too close at this zoom")
        XCTAssertNotNil(ci.dragged(to: CGPoint(x: 10, y: 0), pressure: 1))
        _ = ci.up(at: CGPoint(x: 10, y: 0), modifiers: [])
        XCTAssertEqual(ed.page(pid)?.strokes.first?.points.count, 2)
    }

    // MARK: editor changes for the board

    func testUndoReportsDiffBoundsToHost() throws {
        let (ed, pid, _) = try board()
        let host = RecordingHost(pid)
        ed.register(host)
        let s = Fixtures.line(from: -3000, to: -2900, y: -3000)
        ed.addStroke(s, to: pid)
        host.rects = []
        ed.undo()
        let r = try XCTUnwrap(host.rects.compactMap { $0 }.first, "undo reports a dirty rect, not a full redraw")
        XCTAssertTrue(r.contains(s.bounds))
        XCTAssertLessThan(r.width, 1000)
        host.rects = []
        ed.setPaper(.grid, at: 0)
        XCTAssertTrue(host.rects.contains { $0 == nil }, "page-level change → full redraw")
    }

    func testDiffAffectedBounds() throws {
        let pid = UUID()
        let a = Fixtures.line(from: 0, to: 10, y: 0), b = Fixtures.line(from: 100, to: 110, y: 50)
        let el = PageElement(frame: CGRect(x: -20, y: -20, width: 5, height: 5), content: .image(asset: "a"))
        let d = PageDiff(pageID: pid, removedStrokes: [(0, a)], addedStrokes: [(0, b)], addedElements: [(0, el)])
        let r = try XCTUnwrap(d.affectedBounds)
        XCTAssertTrue(r.contains(a.bounds) && r.contains(b.bounds) && r.contains(el.frame))
        let meta = PageMeta(background: .paper(.lined), paperColor: .white, size: CGSize(width: 1, height: 1))
        XCTAssertNil(PageDiff(pageID: pid, oldMeta: meta, newMeta: meta).affectedBounds)
    }

    func testImageOnBoardIsNotClampedToNominalPage() throws {
        let (ed, pid, _) = try board()
        let name = try ed.assets.add(data: Fixtures.png(width: 400, height: 200), ext: "png")
        ed.addImageElement(named: name, size: CGSize(width: 400, height: 200), to: pid, at: CGPoint(x: -8000, y: 12000))
        let f = try XCTUnwrap(ed.page(pid)?.elements.first?.frame)
        XCTAssertEqual(f.midX, -8000, accuracy: 1e-6)
        XCTAssertEqual(f.midY, 12000, accuracy: 1e-6)
        XCTAssertEqual(f.size, CGSize(width: 400, height: 200))
    }

    func testPasteTextOnBoardGoesToGivenPoint() throws {
        let (ed, pid, _) = try board()
        let pb = NSPasteboard(name: .init("inknote-test-\(UUID())"))
        addTeardownBlock { pb.releaseGlobally() }
        ed.pasteboard = pb
        pb.clearContents()
        pb.setString("ghi chú", forType: .string)
        XCTAssertTrue(ed.pasteFromClipboard(onto: pid, at: CGPoint(x: -700, y: 300)))
        let f = try XCTUnwrap(ed.page(pid)?.elements.first?.frame)
        XCTAssertTrue(f.contains(CGPoint(x: -700, y: 300)))
    }

    func testDocumentDroppedOnBoardBecomesImageElements() async throws {
        let (ed, pid, _) = try board()
        let url = tempDir().appendingPathComponent("doc.pdf")
        try Fixtures.pdf(pages: 3).write(to: url)
        await ed.insertDocumentsAsImages([url], on: pid, at: CGPoint(x: -100, y: -100))
        XCTAssertEqual(ed.notebook.pages.count, 1, "a board never gains pages")
        let els = try XCTUnwrap(ed.page(pid)?.elements)
        XCTAssertEqual(els.count, 3)
        guard els.count == 3 else { return }
        for e in els {
            guard case .image(let asset) = e.content else { return XCTFail("image expected") }
            XCTAssertEqual(ed.assets.imagePixelSize(asset)?.width, 600, "page rendered at 2x")
        }
        XCTAssertEqual(els[0].frame.minX, -100, accuracy: 1e-6)
        XCTAssertGreaterThan(els[1].frame.minY, els[0].frame.maxY)
        XCTAssertEqual(undoDepth(ed), 1)
        let assetFiles = try FileManager.default.contentsOfDirectory(atPath: ed.assets.folder.path)
        XCTAssertFalse(assetFiles.contains { $0.hasSuffix(".pdf") }, "intermediate PDF asset removed")
    }

    // MARK: Stroke stabilizer

    private func steppingClock(_ ci: CanvasInteraction) {
        var t = 0.0
        ci.clock = { t += 0.005; return t }
    }

    func testLevelZeroMatchesPreviousSmoothing() throws {
        let (ed, pid, ci) = try board()
        ed.stabilizerLevel = 0
        ed.tool = .pen
        steppingClock(ci)
        let pts = (0..<40).map { i in CGPoint(x: 100 + CGFloat(i) * 3, y: 100 + 8 * sin(CGFloat(i) * 0.5)) }
        var expected: [InkPoint] = [InkPoint(x: pts[0].x, y: pts[0].y, pressure: 1)]
        _ = ci.down(at: pts[0], pressure: 1, modifiers: [], clickCount: 1)
        for p in pts.dropFirst() {
            _ = ci.dragged(to: p, pressure: 1)
            let last = expected.last!
            if hypot(p.x - last.x, p.y - last.y) >= 0.35 {
                expected.append(InkPoint(x: p.x, y: p.y, pressure: last.pressure + (1 - last.pressure) * 0.35))
            }
        }
        _ = ci.up(at: pts.last!, modifiers: [])
        let got = try XCTUnwrap(ed.page(pid)?.strokes.first).points
        let want = InkMath.smooth(expected, radius: 0.8)
        XCTAssertEqual(got.count, want.count)
        for (g, w) in zip(got, want) {
            XCTAssertEqual(g.x, w.x, accuracy: 1e-9)
            XCTAssertEqual(g.y, w.y, accuracy: 1e-9)
            XCTAssertEqual(g.pressure, w.pressure, accuracy: 1e-9)
        }
    }

    func testStrokeEndsAtPenUpPoint() throws {
        let (ed, pid, ci) = try board()
        ed.stabilizerLevel = 10
        ed.tool = .pen
        steppingClock(ci)
        let end = CGPoint(x: 400, y: 130)
        drag(ci, from: CGPoint(x: 100, y: 100), to: end, steps: 40)
        let last = try XCTUnwrap(ed.page(pid)?.strokes.first?.points.last)
        XCTAssertEqual(last.x, end.x, accuracy: 1e-6)
        XCTAssertEqual(last.y, end.y, accuracy: 1e-6)
    }

    private func noisyCommitted(level: Int) throws -> [InkPoint] {
        let (ed, pid, ci) = try board()
        ed.stabilizerLevel = level
        ed.tool = .pen
        steppingClock(ci)
        func pt(_ i: Int) -> CGPoint {
            CGPoint(x: 100 + CGFloat(i) * 0.2, y: 100 + CGFloat(sin(Double(i) * 2.3) * 1.5))
        }
        _ = ci.down(at: pt(0), pressure: 1, modifiers: [], clickCount: 1)
        for i in 1...200 { _ = ci.dragged(to: pt(i), pressure: 1) }
        _ = ci.up(at: pt(200), modifiers: [])
        return try XCTUnwrap(ed.page(pid)?.strokes.first).points
    }

    func testStabilizerReducesJitterInCommittedStroke() throws {
        func rms(_ pts: [InkPoint]) -> Double {
            let v = pts.dropFirst(20).map { Double($0.y - 100) }
            return (v.map { $0 * $0 }.reduce(0, +) / Double(v.count)).squareRoot()
        }
        let off = rms(try noisyCommitted(level: 0))
        let on = rms(try noisyCommitted(level: 5))
        XCTAssertGreaterThan(off, 0)
        XCTAssertLessThan(on, 0.6 * off)
    }

    func testDotSurvivesStrongStabilizer() throws {
        let (ed, pid, ci) = try board()
        ed.stabilizerLevel = 10
        ed.tool = .pen
        steppingClock(ci)
        _ = ci.down(at: CGPoint(x: 100, y: 100), pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.dragged(to: CGPoint(x: 100.5, y: 100.2), pressure: 1)
        _ = ci.up(at: CGPoint(x: 100.5, y: 100.2), modifiers: [])
        let strokes = try XCTUnwrap(ed.page(pid)?.strokes)
        XCTAssertEqual(strokes.count, 1)
        let s = strokes[0]
        XCTAssertTrue(s.points.contains { hypot($0.x - 100, $0.y - 100) < 1 })
        let xs = s.points.map(\.x), ys = s.points.map(\.y)
        XCTAssertLessThanOrEqual(max(xs.max()! - xs.min()!, ys.max()! - ys.min()!), 2)
    }

    func testFastSmallLoopKeepsSize() throws {
        let (ed, pid, ci) = try board()
        ed.stabilizerLevel = 3
        ed.tool = .pen
        steppingClock(ci)
        let c = CGPoint(x: 200, y: 200), r: CGFloat = 8
        func pt(_ i: Int) -> CGPoint {
            let a = 2 * Double.pi * Double(i) / 30
            return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
        }
        _ = ci.down(at: pt(0), pressure: 1, modifiers: [], clickCount: 1)
        for i in 1...30 { _ = ci.dragged(to: pt(i), pressure: 1) }
        _ = ci.up(at: pt(30), modifiers: [])
        let pts = try XCTUnwrap(ed.page(pid)?.strokes.first).points
        let mean = pts.map { Double(hypot($0.x - c.x, $0.y - c.y)) }.reduce(0, +) / Double(pts.count)
        XCTAssertEqual(mean, 8, accuracy: 8 * 0.15)
    }

    func testHoldSnapStillWorksWithStabilizer() throws {
        let (ed, pid, ci) = try board()
        ed.stabilizerLevel = 5
        ed.tool = .pen
        steppingClock(ci)
        let r = CGRect(x: 0, y: 0, width: 200, height: 120)
        let corners = [r.origin, CGPoint(x: r.maxX, y: 0), CGPoint(x: r.maxX, y: r.maxY),
                       CGPoint(x: 0, y: r.maxY), r.origin]
        _ = ci.down(at: corners[0], pressure: 0.5, modifiers: [], clickCount: 1)
        for k in 0..<4 {
            for i in 1...40 {
                let t = CGFloat(i) / 40
                let a = corners[k], b = corners[k + 1]
                _ = ci.dragged(to: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), pressure: 0.5)
            }
        }
        for _ in 0..<60 { _ = ci.dragged(to: corners[4], pressure: 0.5) }
        XCTAssertNotNil(ci.holdElapsed(token: ci.holdToken))
        _ = ci.up(at: corners[4], modifiers: [])
        let sp = try XCTUnwrap(ed.page(pid)?.strokes.last).points
        for c in corners.dropLast() {
            XCTAssertTrue(sp.contains { hypot($0.x - c.x, $0.y - c.y) < 8 }, "missing corner \(c)")
        }
    }

    func testHighlighterStraightenUnaffected() throws {
        let (ed, pid, ci) = try board()
        ed.stabilizerLevel = 5
        ed.straightHighlighter = true
        ed.tool = .highlighter
        steppingClock(ci)
        drag(ci, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 300, y: 4), steps: 40)
        let s = try XCTUnwrap(ed.page(pid)?.strokes.first)
        XCTAssertEqual(s.points.count, 2)
    }
}
