import AppKit
import XCTest
@testable import InkNoteCore

/// Vẽ các kiểu bút: bút máy theo hướng, nét đứt liền mạch, hạt bút chì neo theo toạ độ trang,
/// và nét đang vẽ trùng với nét đã chốt.
@MainActor
final class PenStyleRenderingTests: XCTestCase {
    private var lib: LibraryStore!

    override func setUp() async throws {
        lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
    }

    // MARK: Helpers

    private func board() throws -> (NotebookEditor, UUID, CanvasInteraction) {
        let id = try lib.createWhiteboard(title: "b")
        let ed = try NotebookEditor(id: id, library: lib)
        let pid = ed.notebook.pages[0].id
        return (ed, pid, CanvasInteraction(editor: ed, pageID: pid))
    }

    private func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// Bitmap RGBA trong suốt, gốc trên-trái như PageRenderer. `scale` là pixel trên point trang,
    /// `origin` là điểm trang nằm ở góc trên-trái bitmap (giống ô của bảng trắng).
    private func render(_ g: StrokeGeometry, kind: StrokeKind = .pen, color: RGBA = .ink,
                        width w: Int, height h: Int, scale: CGFloat = 1, origin: CGPoint = .zero) -> [UInt8] {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -origin.x, y: -origin.y)
        PageRenderer.draw(g, kind: kind, color: color, in: ctx)
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: data, count: w * h * 4))
    }

    private func alpha(_ px: [UInt8], width w: Int, x: Int, y: Int) -> UInt8 { px[(y * w + x) * 4 + 3] }

    /// Khác nhau quá 1 mức (CG khử răng cưa cùng một path dời nguyên pixel vẫn lệch ±1 ở vài pixel mép,
    /// kể cả bút bi không hạt — đó là nhiễu làm tròn, không phải hạt lệch; hạt lệch cho sai số hàng chục mức).
    private func differs(_ a: UInt8, _ b: UInt8) -> Bool { abs(Int(a) - Int(b)) > 1 }

    /// Đường sóng mượt, điểm cách ~1 pt, lực nhấn đổi dần.
    private func wave(from x0: CGFloat = 20, to x1: CGFloat = 280, y: CGFloat = 100) -> [InkPoint] {
        stride(from: x0, through: x1, by: 1).map { x in
            InkPoint(x: x, y: y + 30 * sin(x / 25), pressure: 0.8 + 0.4 * sin(x / 40))
        }
    }

    private func savePNG(_ px: [UInt8], width w: Int, height h: Int, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PEN_STYLE_PNG_DIR"] else { return }
        var copy = px
        let ctx = CGContext(data: &copy, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        guard let img = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: img)
        try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    // MARK: Fountain

    func testFountainWidthFollowsDirection() {
        // Toạ độ trang (y hướng xuống): (1, −1) là lên-phải trên màn hình — dọc theo ngòi, mảnh nhất.
        XCTAssertEqual(StrokeGeometry.fountainFactor(dx: 1, dy: -1), 0.3, accuracy: 1e-6)   // lên-phải
        XCTAssertEqual(StrokeGeometry.fountainFactor(dx: 1, dy: 1), 1.0, accuracy: 1e-6)    // xuống-phải
        XCTAssertEqual(StrokeGeometry.fountainFactor(dx: -1, dy: -1), 1.0, accuracy: 1e-6)  // lên-trái

        func line(dx: CGFloat, dy: CGFloat) -> [InkPoint] {
            (0...20).map { i in InkPoint(x: 50 + CGFloat(i) * 2 * dx, y: 50 + CGFloat(i) * 2 * dy, pressure: 1) }
        }
        let w: CGFloat = 4
        let horiz = StrokeGeometry.make(kind: .pen, style: .fountain, width: w, points: line(dx: 1, dy: 0))
        let diag = StrokeGeometry.make(kind: .pen, style: .fountain, width: w, points: line(dx: 1, dy: 1))
        let anti = StrokeGeometry.make(kind: .pen, style: .fountain, width: w, points: line(dx: 1, dy: -1))
        let hw = horiz.buckets.map(\.width), dw = diag.buckets.map(\.width), aw = anti.buckets.map(\.width)
        XCTAssertEqual(hw.count, 1); XCTAssertEqual(dw.count, 1); XCTAssertEqual(aw.count, 1)
        XCTAssertEqual(hw[0], w * (0.3 + 0.7 * abs(sin(-CGFloat.pi / 4))), accuracy: 0.07)
        XCTAssertEqual(dw[0], w * 1.0, accuracy: 0.07)   // xuống-phải: đậm
        XCTAssertEqual(aw[0], w * 0.3, accuracy: 0.07)   // lên-phải: mảnh
        XCTAssertNotEqual(hw[0], dw[0])
        // Ballpoint không phụ thuộc hướng.
        let bp = StrokeGeometry.make(kind: .pen, style: .ballpoint, width: w, points: line(dx: 1, dy: 1))
        XCTAssertEqual(bp.buckets.map(\.width), [w])
    }

    // MARK: Dashed

    func testDashedIsOneContinuousPathWithDash() {
        let w: CGFloat = 2
        let pts = (0..<200).map { i in InkPoint(x: 10 + CGFloat(i) * 0.5, y: 10, pressure: 0.3 + CGFloat(i % 7) * 0.2) }
        let committed = StrokeGeometry.make(kind: .pen, style: .dashed, width: w, points: pts)
        let live = LiveStrokeBuilder(kind: .pen, width: w, style: .dashed)
        for p in pts { live.append(p) }
        for (name, g) in [("committed", committed), ("live", live.geometry)] {
            XCTAssertEqual(g.buckets.count, 1, name)
            XCTAssertEqual(g.buckets.first?.width, w, "\(name): dashed ignores pressure")
            XCTAssertEqual(g.dash, [3 * w, 2 * w], name)
            // Vẽ ra bitmap: dọc theo đường phải có cả pixel đậm lẫn pixel trống (không phải nét liền).
            let px = render(g, width: 120, height: 20)
            savePNG(px, width: 120, height: 20, "dashed-\(name)")
            var empty = 0, inked = 0
            for x in 14...105 {
                let a = alpha(px, width: 120, x: x, y: 10)
                if a == 0 { empty += 1 } else if a > 200 { inked += 1 }
            }
            XCTAssertGreaterThan(empty, 20, "\(name): dashes have real gaps")
            XCTAssertGreaterThan(inked, 30, "\(name): dashes have ink")
        }
    }

    // MARK: Pencil

    func testPencilDeterministic() {
        let pts = wave()
        let g = StrokeGeometry.make(kind: .pen, style: .pencil, width: 4, points: pts)
        XCTAssertTrue(g.grain)
        XCTAssertEqual(g.alpha, 0.85, accuracy: 1e-6)
        let w = 300, h = 200
        let a = render(g, width: w, height: h)
        savePNG(a, width: w, height: h, "pencil")
        XCTAssertEqual(a, render(g, width: w, height: h), "same draw twice is identical")
        XCTAssertEqual(a, render(StrokeGeometry.make(kind: .pen, style: .pencil, width: 4, points: pts),
                                 width: w, height: h), "fresh geometry, same grain")

        // Có hạt thật: lõi nét không đều một độ mờ.
        var alphas = Set<UInt8>()
        for x in 30..<270 {
            let y = Int((100 + 30 * sin(CGFloat(x) / 25)).rounded(.down))
            alphas.insert(alpha(a, width: w, x: x, y: y))
        }
        XCTAssertGreaterThan(alphas.count, 4, "pencil has grain")

        // Dời gốc nguyên pixel (cuộn / ô khác): hạt neo theo trang nên vùng chồng trùng khít.
        for (ox, oy) in [(37, 23), (150, 61)] {
            let b = render(g, width: w, height: h, origin: P(CGFloat(ox), CGFloat(oy)))
            var diff = 0
            for y in 0..<(h - oy) {
                for x in 0..<(w - ox) where differs(b[(y * w + x) * 4 + 3], a[((y + oy) * w + x + ox) * 4 + 3]) { diff += 1 }
            }
            XCTAssertEqual(diff, 0, "offset (\(ox), \(oy)) lines up with page coordinates")
        }

        // Ô bảng trắng ở zoom 2: hai nửa ghép lại bằng ảnh liền.
        let full = render(g, width: 600, height: 400, scale: 2)
        let left = render(g, width: 300, height: 400, scale: 2)
        let right = render(g, width: 300, height: 400, scale: 2, origin: P(150, 0))
        var seam = 0
        for y in 0..<400 {
            for x in 0..<300 {
                if differs(left[(y * 300 + x) * 4 + 3], full[(y * 600 + x) * 4 + 3]) { seam += 1 }
                if differs(right[(y * 300 + x) * 4 + 3], full[(y * 600 + x + 300) * 4 + 3]) { seam += 1 }
            }
        }
        XCTAssertEqual(seam, 0, "tiles at zoom 2 have no seam")
    }

    // MARK: Live = committed

    func testLiveMatchesCommittedPerStyle() {
        let pts = wave()
        let w = 300, h = 200
        for style in PenStyle.allCases {
            let b = LiveStrokeBuilder(kind: .pen, width: 3, style: style)
            for p in pts { b.append(p) }
            XCTAssertEqual(b.style, style)
            let live = b.geometry
            let committed = StrokeGeometry.make(kind: .pen, style: style, width: 3, points: pts)
            XCTAssertEqual(live.dash, committed.dash, "\(style)")
            XCTAssertEqual(live.grain, committed.grain, "\(style)")
            XCTAssertEqual(live.alpha, committed.alpha, "\(style)")
            let lp = render(live, width: w, height: h), cp = render(committed, width: w, height: h)
            savePNG(lp, width: w, height: h, "live-\(style.rawValue)")
            savePNG(cp, width: w, height: h, "committed-\(style.rawValue)")
            var inked = 0, differ = 0
            for i in stride(from: 0, to: lp.count, by: 4) {
                if lp[i + 3] > 0 || cp[i + 3] > 0 { inked += 1 }
                if (0..<4).contains(where: { abs(Int(lp[i + $0]) - Int(cp[i + $0])) > 48 }) { differ += 1 }
            }
            XCTAssertGreaterThan(inked, 500, "\(style) draws something")
            XCTAssertLessThanOrEqual(Double(differ), Double(inked) * 0.01,
                                     "\(style): \(differ) of \(inked) inked pixels differ")
        }
    }

    // MARK: Interaction

    func testShapeAndSnapUsePenStyle() throws {
        let s = ShapeGeometry.stroke(.rectangle, from: P(0, 0), to: P(50, 40), constrained: false,
                                     color: .ink, width: 2, style: .dashed)
        XCTAssertEqual(s.style, .dashed)

        let (ed, pid, ci) = try board()
        // Bút thường.
        ed.penStyle = .pencil
        ed.tool = .pen
        ci.down(at: P(10, 10), pressure: 0.5, modifiers: [], clickCount: 1)
        XCTAssertEqual(ci.live?.style, .pencil)
        for i in 1...20 { ci.dragged(to: P(10 + CGFloat(i) * 5, 10), pressure: 0.5) }
        ci.up(at: P(110, 10), modifiers: [])
        XCTAssertEqual(ed.page(pid)?.strokes.last?.style, .pencil)

        // Công cụ Hình.
        // Hình có ô kiểu riêng: đổi công cụ trước rồi mới đặt kiểu.
        ed.tool = .shape; ed.penStyle = .fountain; ed.shapeKind = .ellipse
        ci.down(at: P(10, 200), pressure: 0.5, modifiers: [], clickCount: 1)
        ci.dragged(to: P(120, 260), pressure: 0.5)
        XCTAssertEqual(ci.live?.style, .fountain, "shape preview uses pen style")
        ci.up(at: P(120, 260), modifiers: [])
        XCTAssertEqual(ed.page(pid)?.strokes.last?.style, .fountain)

        // Giữ để nắn hình.
        ed.tool = .pen
        ed.penStyle = .dashed
        let corners = [P(0, 400), P(200, 400), P(200, 520), P(0, 520), P(0, 410)]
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
        XCTAssertNotNil(ci.holdElapsed(token: ci.holdToken))
        XCTAssertEqual(ci.live?.style, .dashed, "snapped preview keeps the style")
        ci.up(at: P(0, 410), modifiers: [])
        XCTAssertEqual(ed.page(pid)?.strokes.last?.style, .dashed)
    }

    func testHighlighterIgnoresStyle() throws {
        let b = LiveStrokeBuilder(kind: .highlighter, width: 14, style: .dashed)
        for p in wave() { b.append(p) }
        XCTAssertEqual(b.style, .ballpoint)
        for g in [b.geometry, StrokeGeometry.make(kind: .highlighter, style: .pencil, width: 14, points: wave())] {
            XCTAssertNil(g.dash)
            XCTAssertFalse(g.grain)
            XCTAssertEqual(g.alpha, 1)
            XCTAssertEqual(g.buckets.count, 1)
        }

        let (ed, pid, ci) = try board()
        ed.penStyle = .fountain
        ed.tool = .highlighter
        ci.down(at: P(10, 10), pressure: 0.5, modifiers: [], clickCount: 1)
        XCTAssertEqual(ci.live?.style, .ballpoint)
        for i in 1...20 { ci.dragged(to: P(10 + CGFloat(i) * 5, 12), pressure: 0.5) }
        ci.up(at: P(110, 12), modifiers: [])
        let s = try XCTUnwrap(ed.page(pid)?.strokes.last)
        XCTAssertEqual(s.kind, .highlighter)
        XCTAssertEqual(s.style, .ballpoint)
    }
}
