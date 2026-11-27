import AppKit
import XCTest
@testable import InkNoteCore

@MainActor
final class SelectionScaleTests: XCTestCase {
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

    private func boxSelection() throws -> (NotebookEditor, UUID, CanvasInteraction) {
        let (ed, pid, ci) = try board()
        let img = PageElement(frame: CGRect(x: 100, y: 100, width: 100, height: 100), content: .image(asset: "x.png"))
        ed.mutatePage(pid) { $0.elements.append(img) }
        ed.tool = .lasso
        ed.select(on: pid, strokes: [], elements: [img.id])
        return (ed, pid, ci)
    }

    func testStrokeScaledAboutAnchor() {
        let s = Stroke(kind: .pen, color: .ink, width: 2, points: [InkPoint(x: 10, y: 10, pressure: 0.7)])
        let t = s.scaled(by: 2, about: .zero)
        XCTAssertEqual(t.points[0].x, 20, accuracy: 1e-9)
        XCTAssertEqual(t.points[0].y, 20, accuracy: 1e-9)
        XCTAssertEqual(t.width, 4, accuracy: 1e-9)
        XCTAssertEqual(t.points[0].pressure, 0.7, accuracy: 1e-9)
        XCTAssertNotEqual(t.id, s.id)
    }

    func testStrokeWidthClamp() {
        let s = Stroke(kind: .pen, color: .ink, width: 0.6, points: [InkPoint(x: 1, y: 1, pressure: 1)])
        XCTAssertEqual(s.scaled(by: 0.1, about: .zero).width, 0.5, accuracy: 1e-9)
    }

    func testTextScalesFontsKeepsStyles() {
        let red = RGBA(1, 0, 0, 1)
        let tc = TextContent(string: "abcd", fontSize: 16, color: .ink,
                             runs: [TextRun(length: 2, style: TextStyle(fontSize: 16, bold: true, color: .ink)),
                                    TextRun(length: 2, style: TextStyle(fontSize: 12, color: red))])
        let up = tc.scaledFontSizes(by: 1.5)
        XCTAssertEqual(up.runs?[0].style.fontSize ?? 0, 24, accuracy: 1e-9)
        XCTAssertEqual(up.runs?[0].style.bold, true)
        XCTAssertEqual(up.runs?[1].style.fontSize ?? 0, 18, accuracy: 1e-9)
        XCTAssertEqual(up.runs?[1].style.color, red)
        XCTAssertEqual(up.fontSize, 24, accuracy: 1e-9)
        XCTAssertEqual(up.string, "abcd")
        let down = tc.scaledFontSizes(by: 0.1)
        XCTAssertEqual(down.runs?[0].style.fontSize ?? 0, 4, accuracy: 1e-9)
        XCTAssertEqual(down.runs?[1].style.fontSize ?? 0, 4, accuracy: 1e-9)
    }

    func testImageFrameScaled() {
        let e = PageElement(frame: CGRect(x: 20, y: 30, width: 40, height: 10), content: .image(asset: "a"))
        let t = e.scaled(by: 2, about: CGPoint(x: 10, y: 10))
        XCTAssertEqual(t.id, e.id)
        XCTAssertEqual(t.frame, CGRect(x: 30, y: 50, width: 80, height: 20))
    }

    func testClampedFactor() {
        let b = CGRect(x: 0, y: 0, width: 100, height: 50)
        XCTAssertEqual(SelectionScale.clampedFactor(0.01, bounds: b), 0.12, accuracy: 1e-9)
        XCTAssertEqual(SelectionScale.clampedFactor(2, bounds: b), 2, accuracy: 1e-9)
        XCTAssertEqual(SelectionScale.clampedFactor(.nan, bounds: b), 1)
        XCTAssertEqual(SelectionScale.clampedFactor(3, bounds: .zero), 1)
    }

    func testScaleSelectionOneUndoStep() throws {
        let (ed, pid, _) = try board()
        let st = Fixtures.stroke([(100, 100), (150, 120)])
        let img = PageElement(frame: CGRect(x: 100, y: 150, width: 50, height: 50), content: .image(asset: "x.png"))
        let txt = PageElement(frame: CGRect(x: 100, y: 220, width: 80, height: 30),
                              content: .text(TextContent(string: "hi", fontSize: 10, color: .ink)))
        ed.mutatePage(pid) { $0.strokes.append(st); $0.elements.append(contentsOf: [img, txt]) }
        let before = Fixtures.canonical(try XCTUnwrap(ed.page(pid)))
        ed.select(on: pid, strokes: [st.id], elements: [img.id, txt.id])
        ed.scaleSelection(SelectionScale(anchor: CGPoint(x: 100, y: 100), factor: 2))

        let p = try XCTUnwrap(ed.page(pid))
        XCTAssertEqual(p.strokes.count, 1)
        XCTAssertEqual(p.strokes[0].points[1].x, 200, accuracy: 1e-9)
        XCTAssertEqual(p.strokes[0].points[1].y, 140, accuracy: 1e-9)
        XCTAssertEqual(p.elements.first { $0.id == img.id }?.frame, CGRect(x: 100, y: 200, width: 100, height: 100))
        guard case .text(let tc) = p.elements.first(where: { $0.id == txt.id })!.content else { return XCTFail() }
        XCTAssertEqual(tc.fontSize, 20, accuracy: 1e-9)
        XCTAssertEqual(ed.selection?.strokeIDs, [p.strokes[0].id])
        XCTAssertEqual(ed.selection?.elementIDs, [img.id, txt.id])

        ed.undo()
        XCTAssertEqual(Fixtures.canonical(try XCTUnwrap(ed.page(pid))), before)
    }

    func testScaleNoOpNearOne() throws {
        let (ed, pid, _) = try boxSelection()
        let before = ed.canUndo
        ed.scaleSelection(SelectionScale(anchor: .zero, factor: 1.0005))
        XCTAssertEqual(ed.canUndo, before)
        XCTAssertEqual(ed.page(pid)?.elements.first?.frame, CGRect(x: 100, y: 100, width: 100, height: 100))
    }

    func testInteractionCornerDragScales() throws {
        let (ed, pid, ci) = try boxSelection()
        let b = try XCTUnwrap(ci.selectionDisplayBounds())
        let h = try XCTUnwrap(ci.scaleHandleRects(for: b)?[.bottomRight])
        _ = ci.down(at: CGPoint(x: h.midX, y: h.midY), pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.dragged(to: CGPoint(x: 300, y: 300), pressure: 1)
        let s = try XCTUnwrap(ci.selectionScale)
        XCTAssertEqual(s.factor, 2, accuracy: 1e-9)
        XCTAssertEqual(s.anchor, CGPoint(x: 100, y: 100))
        let disp = try XCTUnwrap(ci.selectionDisplayBounds())
        XCTAssertEqual(disp, CGRect(x: 100, y: 100, width: 200, height: 200).insetBy(dx: -4, dy: -4))
        _ = ci.up(at: CGPoint(x: 300, y: 300), modifiers: [])
        XCTAssertNil(ci.selectionScale)
        XCTAssertEqual(ed.page(pid)?.elements.first?.frame, CGRect(x: 100, y: 100, width: 200, height: 200))
    }

    func testDragPastAnchorClamps() throws {
        let (ed, pid, ci) = try boxSelection()
        let b = try XCTUnwrap(ci.selectionDisplayBounds())
        let h = try XCTUnwrap(ci.scaleHandleRects(for: b)?[.bottomRight])
        _ = ci.down(at: CGPoint(x: h.midX, y: h.midY), pressure: 1, modifiers: [], clickCount: 1)
        _ = ci.dragged(to: CGPoint(x: 0, y: 0), pressure: 1)
        XCTAssertEqual(try XCTUnwrap(ci.selectionScale).factor, 0.12, accuracy: 1e-9)
        _ = ci.dragged(to: CGPoint(x: CGFloat.nan, y: 0), pressure: 1)
        XCTAssertEqual(try XCTUnwrap(ci.selectionScale).factor, 1, accuracy: 1e-9)
        _ = ci.dragged(to: CGPoint(x: 0, y: 0), pressure: 1)
        _ = ci.up(at: .zero, modifiers: [])
        let f = try XCTUnwrap(ed.page(pid)?.elements.first?.frame)
        XCTAssertEqual(f.width, 12, accuracy: 1e-9)
        XCTAssertEqual(f.minX, 100, accuracy: 1e-9)
    }

    func testSingleTextKeepsWidthHandle() throws {
        let (ed, pid, ci) = try board()
        let t = PageElement(frame: CGRect(x: 100, y: 100, width: 100, height: 40),
                            content: .text(TextContent(string: "x", fontSize: 12, color: .ink)))
        ed.mutatePage(pid) { $0.elements.append(t) }
        ed.select(on: pid, strokes: [], elements: [t.id])
        let b = try XCTUnwrap(ci.selectionDisplayBounds())
        XCTAssertNil(ci.scaleHandleRects(for: b))
        XCTAssertNotNil(ci.resizeHandleRect(for: b))
    }

    func testSingleImageGetsCorners() throws {
        let (ed, _, ci) = try boxSelection()
        defer { withExtendedLifetime(ed) {} }
        let b = try XCTUnwrap(ci.selectionDisplayBounds())
        XCTAssertEqual(ci.scaleHandleRects(for: b)?.count, 4)
        XCTAssertNil(ci.resizeHandleRect(for: b))
    }

    func testHandleSizeFollowsViewScale() throws {
        let (ed, _, ci) = try boxSelection()
        defer { withExtendedLifetime(ed) {} }
        ci.viewScale = 4
        let b = try XCTUnwrap(ci.selectionDisplayBounds())
        let h = try XCTUnwrap(ci.scaleHandleRects(for: b)?[.topLeft])
        XCTAssertEqual(h.width, 2.5, accuracy: 1e-9)
        XCTAssertEqual(h.midX, b.minX, accuracy: 1e-9)
    }

    func testRenderTransformScalesMovingElementFrame() throws {
        let img = PageElement(frame: CGRect(x: 100, y: 100, width: 100, height: 100), content: .image(asset: "x"))
        var o = RenderOptions()
        o.movingIDs = [img.id]
        o.selectionScale = SelectionScale(anchor: CGPoint(x: 100, y: 100), factor: 2)
        XCTAssertEqual(PageRenderer.frame(of: img, o), CGRect(x: 100, y: 100, width: 200, height: 200))
    }
}
