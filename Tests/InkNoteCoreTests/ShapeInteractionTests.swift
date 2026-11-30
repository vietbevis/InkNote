import AppKit
import XCTest
@testable import InkNoteCore

@MainActor
final class ShapeInteractionTests: XCTestCase {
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

    private func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private func drawShape(_ ci: CanvasInteraction, _ a: CGPoint, _ b: CGPoint, shift: Bool = false) {
        ci.down(at: a, pressure: 0.5, modifiers: [], clickCount: 1)
        ci.shiftHeld = shift
        ci.dragged(to: b, pressure: 0.5)
        ci.up(at: b, modifiers: shift ? [.shift] : [])
    }

    /// Hình chữ nhật nhiễu, mở (chưa khép hẳn), đi qua dragged.
    private func feedNoisyRect(_ ci: CanvasInteraction) {
        let corners = [P(0, 0), P(200, 0), P(200, 120), P(0, 120), P(0, 10)]
        ci.down(at: corners[0], pressure: 0.5, modifiers: [], clickCount: 1)
        var k = 0
        for (a, b) in zip(corners, corners.dropFirst()) {
            let n = Int(hypot(b.x - a.x, b.y - a.y) / 2)
            for i in 1...n {
                let t = CGFloat(i) / CGFloat(n)
                k += 1
                let j: CGFloat = k % 2 == 0 ? 1 : -1
                ci.dragged(to: P(a.x + (b.x - a.x) * t + j * 0.5, a.y + (b.y - a.y) * t - j * 0.5), pressure: 0.5)
            }
        }
    }

    func testShapeDragCommitsOnePenStroke() throws {
        let (ed, pid, ci) = try board()
        ed.tool = .shape; ed.shapeKind = .rectangle
        let before = ed.page(pid)!.strokes.count
        drawShape(ci, P(10, 10), P(110, 60))
        let strokes = ed.page(pid)!.strokes
        XCTAssertEqual(strokes.count, before + 1)
        let s = strokes.last!
        XCTAssertEqual(s.kind, .pen)
        XCTAssertEqual(s.color, ed.penColor)
        XCTAssertEqual(s.width, ed.penWidth)
        let xs = s.points.map(\.x), ys = s.points.map(\.y)
        XCTAssertEqual(xs.min()!, 10, accuracy: 0.01)
        XCTAssertEqual(ys.min()!, 10, accuracy: 0.01)
        XCTAssertEqual(xs.max()! - xs.min()!, 100, accuracy: 0.01)
        XCTAssertEqual(ys.max()! - ys.min()!, 50, accuracy: 0.01)
        XCTAssertTrue(ed.canUndo)
        ed.undo()
        XCTAssertEqual(ed.page(pid)!.strokes.count, before)
        XCTAssertNil(ci.live)
    }

    func testShapeShiftMakesSquare() throws {
        let (ed, pid, ci) = try board()
        ed.tool = .shape; ed.shapeKind = .rectangle
        drawShape(ci, P(10, 10), P(110, 60), shift: true)
        let s = ed.page(pid)!.strokes.last!
        let xs = s.points.map(\.x), ys = s.points.map(\.y)
        XCTAssertEqual(xs.max()! - xs.min()!, ys.max()! - ys.min()!, accuracy: 0.01)
    }

    func testTinyShapeDragCommitsNothing() throws {
        let (ed, pid, ci) = try board()
        ed.tool = .shape
        ci.viewScale = 4
        let before = ed.page(pid)!.strokes.count
        drawShape(ci, P(10, 10), P(10.4, 10))
        XCTAssertEqual(ed.page(pid)!.strokes.count, before)
        XCTAssertNil(ci.live)
        XCTAssertEqual(ci.phase, .idle)
    }

    func testShapeLivePreviewDirtyCoversShrink() throws {
        let (ed, _, ci) = try board()
        ed.tool = .shape; ed.shapeKind = .rectangle
        ci.down(at: P(0, 0), pressure: 0.5, modifiers: [], clickCount: 1)
        ci.dragged(to: P(200, 200), pressure: 0.5)
        let first = ci.live!.bounds
        let d2 = ci.dragged(to: P(50, 50), pressure: 0.5)
        XCTAssertNotNil(d2)
        XCTAssertTrue(d2!.contains(first))
    }

    func testHoldSnapsRectangle() throws {
        let (ed, pid, ci) = try board()
        ed.tool = .pen
        let before = ed.page(pid)!.strokes.count
        feedNoisyRect(ci)
        let dirty = ci.holdElapsed(token: ci.holdToken)
        XCTAssertNotNil(dirty)
        let pts = ci.live!.points
        for c in [P(0, 0), P(200, 0), P(200, 120), P(0, 120)] {
            XCTAssertTrue(pts.contains { hypot($0.x - c.x, $0.y - c.y) < 6 }, "thiếu góc \(c)")
        }
        XCTAssertNil(ci.dragged(to: P(300, 300), pressure: 0.5))
        XCTAssertEqual(ci.live!.points.count, pts.count)
        ci.up(at: P(300, 300), modifiers: [])
        let strokes = ed.page(pid)!.strokes
        XCTAssertEqual(strokes.count, before + 1)
        let sp = strokes.last!.points
        for c in [P(0, 0), P(200, 0), P(200, 120), P(0, 120)] {
            XCTAssertTrue(sp.contains { hypot($0.x - c.x, $0.y - c.y) < 6 })
        }
        XCTAssertEqual(sp.count, pts.count)
    }

    private func feed(_ ci: CanvasInteraction, _ pts: [CGPoint]) {
        ci.down(at: pts[0], pressure: 0.5, modifiers: [], clickCount: 1)
        for p in pts.dropFirst() { ci.dragged(to: p, pressure: 0.5) }
    }

    private func circlePath(r: CGFloat, step: CGFloat) -> [CGPoint] {
        let n = max(24, Int(2 * CGFloat.pi * r / step))
        return (0...n).map { i in
            let t = 2 * CGFloat.pi * CGFloat(i) / CGFloat(n)
            return P(100 + r * cos(t), 100 + r * sin(t))
        }
    }

    func testHoldIgnoresSmallLoopOnScreen() throws {
        let (ed, _, ci) = try board()
        ed.tool = .pen
        feed(ci, circlePath(r: 10, step: 1))
        XCTAssertNil(ci.holdElapsed(token: ci.holdToken))
    }

    func testHoldIgnoresCursiveWave() throws {
        let (ed, _, ci) = try board()
        ed.tool = .pen
        feed(ci, (0...100).map { P(CGFloat($0), 100 + 3 * sin(CGFloat($0) * 0.63)) })
        XCTAssertNil(ci.holdElapsed(token: ci.holdToken))
    }

    func testHoldSnapsCircleThatIs50ScreenPointsAtZoom4() throws {
        let (ed, _, ci) = try board()
        ed.tool = .pen
        ci.viewScale = 4
        feed(ci, circlePath(r: 6.25, step: 0.25))
        XCTAssertNotNil(ci.holdElapsed(token: ci.holdToken))
    }

    func testSecondHoldAfterSnapIsNil() throws {
        let (ed, _, ci) = try board()
        ed.tool = .pen
        feedNoisyRect(ci)
        XCTAssertNotNil(ci.holdElapsed(token: ci.holdToken))
        XCTAssertNil(ci.holdElapsed(token: ci.holdToken))
    }

    func testHoldStaleTokenIgnored() throws {
        let (ed, _, ci) = try board()
        ed.tool = .pen
        feedNoisyRect(ci)
        let old = ci.holdToken
        ci.dragged(to: P(0, 40), pressure: 0.5)
        ci.dragged(to: P(0, 60), pressure: 0.5)
        XCTAssertNotEqual(ci.holdToken, old)
        XCTAssertNil(ci.holdElapsed(token: old))
    }

    func testHoldAfterUpOrResetIgnored() throws {
        let (ed, _, ci) = try board()
        ed.tool = .pen
        feedNoisyRect(ci)
        var t = ci.holdToken
        ci.up(at: P(0, 10), modifiers: [])
        XCTAssertNil(ci.holdElapsed(token: t))
        feedNoisyRect(ci)
        t = ci.holdToken
        ci.reset()
        XCTAssertNil(ci.holdElapsed(token: t))
    }

    func testHoldOnScribbleKeepsFreehand() throws {
        let (ed, pid, ci) = try board()
        ed.tool = .pen
        let before = ed.page(pid)!.strokes.count
        let m = [P(0, 100), P(0, 0), P(40, 80), P(80, 0), P(120, 80), P(160, 0), P(200, 100)]
        ci.down(at: m[0], pressure: 0.5, modifiers: [], clickCount: 1)
        for (a, b) in zip(m, m.dropFirst()) {
            let n = Int(hypot(b.x - a.x, b.y - a.y) / 2)
            for i in 1...n {
                let t = CGFloat(i) / CGFloat(n)
                ci.dragged(to: P(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t), pressure: 0.5)
            }
        }
        let n = ci.live!.points.count
        XCTAssertNil(ci.holdElapsed(token: ci.holdToken))
        XCTAssertEqual(ci.live!.points.count, n)
        ci.dragged(to: P(210, 110), pressure: 0.5)
        XCTAssertEqual(ci.live!.points.count, n + 1)
        ci.up(at: P(210, 110), modifiers: [])
        XCTAssertEqual(ed.page(pid)!.strokes.count, before + 1)
    }

    func testHighlighterHoldDoesNothing() throws {
        let (ed, _, ci) = try board()
        ed.tool = .highlighter
        feedNoisyRect(ci)
        XCTAssertNil(ci.holdElapsed(token: ci.holdToken))
    }

    func testHoldToleranceIsOnScreen() throws {
        let (ed, _, ci) = try board()
        ed.tool = .pen
        ci.viewScale = 4
        ci.down(at: P(10, 10), pressure: 0.5, modifiers: [], clickCount: 1)
        let t = ci.holdToken
        ci.dragged(to: P(10.5, 10), pressure: 0.5)
        XCTAssertEqual(ci.holdToken, t)
        ci.dragged(to: P(11.5, 10), pressure: 0.5)
        XCTAssertNotEqual(ci.holdToken, t)
    }

    func testShapeToolOptionsAndKey() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .shape, hasSelection: false), [.shapeKind, .colors, .widths, .penStyle])
        XCTAssertEqual(WidthSlot.shape.defaultFavourites, WidthSlot.pen(.ballpoint).defaultFavourites)
        XCTAssertEqual(Tool.shape.key, "s")
        XCTAssertEqual(Tool.shape.title, "Hình")
        XCTAssertEqual(Tool.shape.symbol, "square.on.circle")
        XCTAssertEqual(Tool.allCases[2], .shape)
    }
}
