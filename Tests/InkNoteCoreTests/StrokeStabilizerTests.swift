import XCTest
@testable import InkNoteCore

final class StrokeStabilizerTests: XCTestCase {
    private let rate = 200.0

    /// Đường thẳng theo hướng `dir` (vector đơn vị) ở tốc độ màn hình `speed` px/s, lấy mẫu 200 Hz,
    /// cộng nhiễu vuông góc xác định `sin(i * 2.3) * noise`. Trả về điểm theo toạ độ màn hình.
    private func samples(speed: Double, seconds: Double, dir: CGPoint = CGPoint(x: 1, y: 0),
                         noise: Double = 0) -> [(p: CGPoint, t: TimeInterval)] {
        let n = Int(seconds * rate)
        let normal = CGPoint(x: -dir.y, y: dir.x)
        return (0...n).map { i in
            let t = Double(i) / rate
            let off = CGFloat(sin(Double(i) * 2.3) * noise)
            let d = CGFloat(speed * t)
            return (CGPoint(x: 100 + dir.x * d + normal.x * off, y: 100 + dir.y * d + normal.y * off), t)
        }
    }

    private func run(level: Int, viewScale: CGFloat = 1, input: [(p: CGPoint, t: TimeInterval)]) -> [CGPoint] {
        var s = StrokeStabilizer(level: level, viewScale: viewScale,
                                 start: CGPoint(x: input[0].p.x / viewScale, y: input[0].p.y / viewScale),
                                 time: input[0].t)
        return input.map { s.filter(CGPoint(x: $0.p.x / viewScale, y: $0.p.y / viewScale), time: $0.t) }
    }

    private func rmsPerpendicular(_ pts: [CGPoint], skip: Int) -> Double {
        let v = pts.dropFirst(skip).map { Double($0.y - 100) }
        return (v.map { $0 * $0 }.reduce(0, +) / Double(v.count)).squareRoot()
    }

    func testLevelZeroIsIdentity() {
        let input = samples(speed: 100, seconds: 0.5, noise: 1.5)
        let out = run(level: 0, input: input)
        for (o, i) in zip(out, input) { XCTAssertEqual(o, i.p) }
        XCTAssertTrue(StrokeStabilizer(level: 0, viewScale: 1, start: .zero, time: 0).isOff)
    }

    func testClampAndLabels() {
        XCTAssertEqual(StrokeStabilizer.clamp(-2), 0)
        XCTAssertEqual(StrokeStabilizer.clamp(42), 10)
        let expected = [0: "Tắt", 1: "Nhẹ", 3: "Nhẹ", 4: "Vừa", 6: "Vừa", 7: "Mạnh", 10: "Mạnh"]
        for (level, label) in expected { XCTAssertEqual(StrokeStabilizer.label(for: level), label) }
    }

    func testFinishRadius() {
        XCTAssertEqual(StrokeStabilizer.finishRadius(level: 0, viewScale: 2), 0.4, accuracy: 1e-9)
        for l in 0..<10 {
            XCTAssertGreaterThan(StrokeStabilizer.finishRadius(level: l + 1, viewScale: 1),
                                 StrokeStabilizer.finishRadius(level: l, viewScale: 1))
        }
        XCTAssertLessThanOrEqual(StrokeStabilizer.finishRadius(level: 10, viewScale: 1), 4)
    }

    func testReducesSlowJitter() {
        let input = samples(speed: 40, seconds: 1, noise: 1.5)
        let raw = rmsPerpendicular(input.map(\.p), skip: 20)
        let l3 = rmsPerpendicular(run(level: 3, input: input), skip: 20)
        let l10 = rmsPerpendicular(run(level: 10, input: input), skip: 20)
        XCTAssertLessThanOrEqual(l3, 0.5 * raw)
        XCTAssertLessThan(l10, l3)
    }

    func testFastMotionLagIsSmall() {
        let input = samples(speed: 800, seconds: 0.15)
        let out = run(level: 3, input: input)
        let d = hypot(input.last!.p.x - out.last!.x, input.last!.p.y - out.last!.y)
        XCTAssertLessThan(d, 10)
    }

    func testStaysOnStraightLine() {
        let r = CGFloat(0.5).squareRoot()
        let dir = CGPoint(x: r, y: r)
        let out = run(level: 10, input: samples(speed: 300, seconds: 1, dir: dir))
        for p in out {
            // khoảng cách tới đường chéo y = x (đi qua (100, 100))
            XCTAssertLessThan(abs(Double(p.x - p.y)) * Double(r), 0.01)
        }
    }

    func testZoomIndependent() {
        let input = samples(speed: 120, seconds: 0.5, noise: 1.5)
        let a = run(level: 5, viewScale: 1, input: input)
        let b = run(level: 5, viewScale: 2, input: input)
        for (pa, pb) in zip(a, b) {
            XCTAssertEqual(pa.x, pb.x * 2, accuracy: 1e-6)
            XCTAssertEqual(pa.y, pb.y * 2, accuracy: 1e-6)
        }
    }
}
