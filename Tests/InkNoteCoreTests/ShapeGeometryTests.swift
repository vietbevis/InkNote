import XCTest
@testable import InkNoteCore

final class ShapeGeometryTests: XCTestCase {
    private func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    private func ink(_ pts: [CGPoint]) -> [InkPoint] { pts.map { InkPoint(x: $0.x, y: $0.y, pressure: 1) } }
    private func jit(_ i: Int, _ amp: CGFloat) -> CGPoint {
        CGPoint(x: amp * sin(CGFloat(i) * 1.7), y: amp * cos(CGFloat(i) * 2.3))
    }
    private func assertPts(_ a: [CGPoint], _ b: [CGPoint], acc: CGFloat = 0.001, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, file: file, line: line)
        for (p, q) in zip(a, b) {
            XCTAssertEqual(p.x, q.x, accuracy: acc, file: file, line: line)
            XCTAssertEqual(p.y, q.y, accuracy: acc, file: file, line: line)
        }
    }
    /// Mẫu chu vi đa giác kín mỗi `step` pt (dừng ngay trước điểm đầu), thêm jitter. Bỏ các điểm cuối còn cách điểm đầu
    /// dưới `stopShort` pt để nét thật sự chưa khép hẳn.
    private func sample(_ corners: [CGPoint], step: CGFloat, jitter: CGFloat, stopShort: CGFloat) -> [InkPoint] {
        var out: [CGPoint] = []
        let ring = corners + [corners[0]]
        for i in 0..<(ring.count - 1) {
            let a = ring[i], b = ring[i + 1]
            let d = hypot(b.x - a.x, b.y - a.y)
            let n = Int(d / step)
            for k in 0..<n {
                let t = CGFloat(k) / CGFloat(n)
                out.append(P(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
            }
        }
        while out.count > 3, let f = out.first, let l = out.last, hypot(l.x - f.x, l.y - f.y) < stopShort { out.removeLast() }
        return ink(out.enumerated().map { P($1.x + jit($0, jitter).x, $1.y + jit($0, jitter).y) })
    }

    private func arc(rx: CGFloat, ry: CGFloat) -> [CGPoint] {
        var out: [CGPoint] = []
        for i in 0..<120 {
            let t: CGFloat = 2 * CGFloat.pi * CGFloat(i) / 124
            let j = jit(i, 2)
            out.append(CGPoint(x: 300 + rx * cos(t) + j.x, y: 300 + ry * sin(t) + j.y))
        }
        return out
    }

    func testRectangleOutlineAndConstrained() {
        assertPts(ShapeGeometry.outline(.rectangle, from: P(10, 10), to: P(50, 30), constrained: false, width: 2),
                  [P(10, 10), P(50, 10), P(50, 30), P(10, 30), P(10, 10)])
        let o = ShapeGeometry.outline(.rectangle, from: P(10, 10), to: P(50, 30), constrained: true, width: 2)
        XCTAssertEqual(o[2].x - o[0].x, 40, accuracy: 0.001)
        XCTAssertEqual(o[2].y - o[0].y, 40, accuracy: 0.001)
    }

    func testTriangleApexTopMiddle() {
        assertPts(ShapeGeometry.outline(.triangle, from: P(0, 0), to: P(40, 30), constrained: false, width: 2),
                  [P(20, 0), P(40, 30), P(0, 30), P(20, 0)])
    }

    func testLineConstrainedSnaps45() {
        let o = ShapeGeometry.outline(.line, from: P(0, 0), to: P(100, 10), constrained: true, width: 2)
        XCTAssertEqual(o.count, 2)
        XCTAssertEqual(o[1].x, hypot(100, 10), accuracy: 0.01)
        XCTAssertEqual(o[1].y, 0, accuracy: 0.01)
    }

    func testArrowHeadLengthAndCap() {
        let a = ShapeGeometry.outline(.arrow, from: P(0, 0), to: P(100, 0), constrained: false, width: 2)
        XCTAssertEqual(a.count, 5)
        XCTAssertEqual(hypot(a[2].x - a[1].x, a[2].y - a[1].y), 12, accuracy: 0.001)
        let b = ShapeGeometry.outline(.arrow, from: P(0, 0), to: P(20, 0), constrained: false, width: 2)
        XCTAssertEqual(hypot(b[2].x - b[1].x, b[2].y - b[1].y), 8, accuracy: 0.001)
    }

    func testDensifiedSpacingKeepsVertices() {
        let v = [P(0, 0), P(10, 0), P(10, 7.3), P(0, 0)]
        let d = ShapeGeometry.densified(v)
        for (a, b) in zip(d, d.dropFirst()) {
            XCTAssertLessThanOrEqual(hypot(b.x - a.x, b.y - a.y), 1.5 + 1e-9)
        }
        for p in v { XCTAssertTrue(d.contains { $0.x == p.x && $0.y == p.y }) }
        XCTAssertTrue(d.allSatisfy { $0.pressure == 1 })
    }

    func testStrokeIsPen() {
        let c = RGBA(0.1, 0.2, 0.3)
        let s = ShapeGeometry.stroke(.ellipse, from: P(0, 0), to: P(40, 20), constrained: false, color: c, width: 3)
        XCTAssertEqual(s.kind, .pen)
        XCTAssertEqual(s.color, c)
        XCTAssertEqual(s.width, 3)
        XCTAssertGreaterThan(s.points.count, 72)
    }

    func testRecognizeNoisyRectangle() {
        let truth = [P(0, 0), P(200, 0), P(200, 120), P(0, 120)]
        let pts = sample(truth, step: 2, jitter: 2, stopShort: 10)
        guard case .polygon(let c)? = ShapeRecognizer.recognize(pts) else { return XCTFail("không nhận ra") }
        XCTAssertEqual(c.count, 4)
        for t in truth { XCTAssertTrue(c.contains { hypot($0.x - t.x, $0.y - t.y) < 6 }, "thiếu góc \(t)") }
        for i in 0..<4 {
            let n = c[(i + 1) % 4]
            XCTAssertTrue(c[i].x == n.x || c[i].y == n.y)
        }
    }

    func testRecognizeTiltedQuadKeepsCorners() {
        let a = 30 * CGFloat.pi / 180
        let base = [P(0, 0), P(100, 0), P(100, 100), P(0, 100)]
        var truth: [CGPoint] = []
        for q in base {
            let x: CGFloat = q.x * cos(a) - q.y * sin(a)
            let y: CGFloat = q.x * sin(a) + q.y * cos(a)
            truth.append(CGPoint(x: x, y: y))
        }
        guard case .polygon(let c)? = ShapeRecognizer.recognize(sample(truth, step: 2, jitter: 1, stopShort: 6)) else { return XCTFail() }
        XCTAssertEqual(c.count, 4)
        var axisEdges = 0
        for i in 0..<4 {
            let n = c[(i + 1) % 4]
            if c[i].x == n.x || c[i].y == n.y { axisEdges += 1 }
        }
        XCTAssertEqual(axisEdges, 0)
        for t in truth { XCTAssertTrue(c.contains { hypot($0.x - t.x, $0.y - t.y) < 6 }) }
    }

    func testRecognizeTriangle() {
        let truth = [P(100, 0), P(200, 150), P(0, 150)]
        guard case .polygon(let c)? = ShapeRecognizer.recognize(sample(truth, step: 2, jitter: 1.5, stopShort: 6)) else { return XCTFail() }
        XCTAssertEqual(c.count, 3)
        for t in truth { XCTAssertTrue(c.contains { hypot($0.x - t.x, $0.y - t.y) < 6 }) }
    }

    /// Chữ "o"/"0" viết tay: elip kín, mẫu mỗi ~1 pt, jitter nhỏ, hơi chồng đầu.
    private func loop(w: CGFloat, h: CGFloat) -> [InkPoint] {
        let n = max(24, Int(CGFloat.pi * (w + h) / 2))
        return ink((0...(n + 2)).map { i in
            let t = 2 * CGFloat.pi * CGFloat(i) / CGFloat(n) - CGFloat.pi / 2
            let j = jit(i, 0.3)
            return P(100 + w / 2 * cos(t) + j.x, 100 + h / 2 * sin(t) + j.y)
        })
    }

    /// Chữ "D": nét sổ thẳng rồi vòng bán nguyệt về đỉnh.
    private func letterD(h: CGFloat) -> [InkPoint] {
        var out: [CGPoint] = []
        let w = h * 0.7
        for i in 0..<Int(h) { out.append(P(100, 100 + CGFloat(i))) }
        let n = Int(CGFloat.pi * h / 2)
        for i in 0...n {
            let t = CGFloat.pi / 2 - CGFloat.pi * CGFloat(i) / CGFloat(n)
            out.append(P(100 + w * cos(t), 100 + h / 2 + h / 2 * sin(t) * -1))
        }
        return ink(out.enumerated().map { P($1.x + jit($0, 0.3).x, $1.y + jit($0, 0.3).y) })
    }

    private func assertNoPolygon(_ pts: [InkPoint], _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        for smooth in [false, true] {
            let input = smooth ? InkMath.smooth(pts, radius: 0.8) : pts
            if case .polygon? = ShapeRecognizer.recognize(input) {
                XCTFail("\(name) smooth=\(smooth) bị nhận là đa giác", file: file, line: line)
            }
        }
    }

    func testSmallHandwrittenLoopsNeverBecomePolygons() {
        for s in [12, 14, 16, 20, 24, 28] as [CGFloat] {
            assertNoPolygon(loop(w: s, h: s), "o \(s)")
            assertNoPolygon(loop(w: s * 0.8, h: s), "o hẹp \(s)")
        }
        for h in [14, 18, 22] as [CGFloat] { assertNoPolygon(letterD(h: h), "D \(h)") }
    }

    func testCursiveWaveIsNotALine() {
        let wave = ink((0...100).map { P(CGFloat($0), 100 + 3 * sin(CGFloat($0) * 0.63)) })
        XCTAssertNil(ShapeRecognizer.recognize(wave))
    }

    func testRecognizeCircle() {
        let pts = arc(rx: 60, ry: 60)
        guard case .ellipse(let r)? = ShapeRecognizer.recognize(ink(pts)) else { return XCTFail() }
        XCTAssertEqual(r.width, r.height, accuracy: 0.001)
        XCTAssertEqual(r.width, 120, accuracy: 8)
    }

    func testRecognizeEllipse() {
        let pts = arc(rx: 100, ry: 50)
        guard case .ellipse(let r)? = ShapeRecognizer.recognize(ink(pts)) else { return XCTFail() }
        XCTAssertEqual(r.width, 200, accuracy: 8)
        XCTAssertEqual(r.height, 100, accuracy: 8)
    }

    func testRecognizeLineSnapsHorizontal() {
        let pts = (0...50).map { P(CGFloat($0) * 4, 100 + CGFloat($0 % 2) * 1.0) }
        let pts2 = pts + [P(200, 103)]
        guard case .line(let a, let b)? = ShapeRecognizer.recognize(ink(pts2)) else { return XCTFail() }
        XCTAssertEqual(a.y, b.y)
    }

    func testRejectsOpenScribbleAndTiny() {
        let m = [P(0, 100), P(0, 0), P(40, 80), P(80, 0), P(120, 80), P(160, 0), P(200, 100)]
        XCTAssertNil(ShapeRecognizer.recognize(ink(ShapeGeometry.densified(m, spacing: 2).map(\.cg))))
        let tiny = sample([P(0, 0), P(10, 0), P(10, 5), P(0, 5)], step: 1, jitter: 0, stopShort: 1)
        XCTAssertNil(ShapeRecognizer.recognize(tiny))
    }

    func testRejectsStarFivePlusCorners() {
        var star: [CGPoint] = []
        for i in 0..<5 {
            let a = -CGFloat.pi / 2 + CGFloat(i) * 4 * CGFloat.pi / 5
            star.append(P(100 + 100 * cos(a), 100 + 100 * sin(a)))
        }
        // vẽ liền một nét 5 cánh: 0→2→4→1→3 → về 0
        XCTAssertNil(ShapeRecognizer.recognize(sample(star, step: 2, jitter: 1, stopShort: 6)))
    }

    /// Nét hình đã chốt: không có điểm trùng liên tiếp hay đoạn dài hơn khoảng chia, nên ribbon vẽ không có "bậc"
    /// do hình học (vết nhỏ trên cạnh dưới trong ảnh SNAP đến từ lớp vẽ của cửa sổ, không phải từ điểm).
    func testDensifiedOutlinesHaveNoDuplicateOrLongSegments() {
        for kind in ShapeKind.allCases {
            let st = ShapeGeometry.stroke(kind, from: CGPoint(x: 10, y: 20), to: CGPoint(x: 130.3, y: 91.7),
                                          constrained: false, color: .ink, width: 3)
            for i in 1..<st.points.count {
                let d = hypot(st.points[i].x - st.points[i - 1].x, st.points[i].y - st.points[i - 1].y)
                XCTAssertGreaterThan(d, 1e-6, "\(kind) trùng điểm tại \(i)")
                XCTAssertLessThanOrEqual(d, 1.5 + 1e-9, "\(kind) đoạn dài tại \(i)")
            }
        }
        let r = ShapeGeometry.stroke(.rectangle, from: CGPoint(x: 10, y: 20), to: CGPoint(x: 130.3, y: 91.7),
                                     constrained: false, color: .ink, width: 3)
        XCTAssertEqual(r.points.first?.x, r.points.last?.x)
        XCTAssertEqual(r.points.first?.y, r.points.last?.y)
        // Cạnh dưới: mọi điểm có y đúng bằng y1 (không lệch dù chỉ 1e-9).
        let bottom = r.points.filter { $0.y > 91 }
        XCTAssertTrue(bottom.count > 50 && bottom.allSatisfy { $0.y == 91.7 })
    }
}
