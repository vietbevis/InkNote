import XCTest
@testable import InkNoteCore

final class InkMathTests: XCTestCase {
    func testSmoothKeepsEndpointsAndCount() {
        var rng = SeededRNG(seed: 1)
        let pts = (0..<40).map { i in
            InkPoint(x: CGFloat(i) * 3 + CGFloat.random(in: -2...2, using: &rng),
                     y: CGFloat.random(in: -3...3, using: &rng), pressure: 1)
        }
        let out = InkMath.smooth(pts, radius: 2)
        XCTAssertEqual(out.count, pts.count)
        XCTAssertEqual(out.first, pts.first)
        XCTAssertEqual(out.last, pts.last)
        // Làm mượt phải giảm độ lệch y so với dữ liệu nhiễu.
        let varIn = pts.map { $0.y * $0.y }.reduce(0, +)
        let varOut = out.map { $0.y * $0.y }.reduce(0, +)
        XCTAssertLessThan(varOut, varIn)
    }

    func testSmoothLeavesShortStrokesAlone() {
        let two = Fixtures.points([(0, 0), (5, 5)])
        XCTAssertEqual(InkMath.smooth(two, radius: 3), two)
        let three = Fixtures.points([(0, 0), (5, 9), (10, 0)])
        XCTAssertEqual(InkMath.smooth(three, radius: 0), three)
    }

    func testInterpolateAddsPointsOnLongSegments() {
        let pts = Fixtures.points([(0, 0), (60, 0), (120, 10)])
        let out = InkMath.interpolate(pts)
        XCTAssertGreaterThan(out.count, pts.count)
        XCTAssertEqual(out.first, pts.first)
        XCTAssertEqual(out.last, pts.last)
        // Điểm gốc vẫn còn trong kết quả.
        XCTAssertTrue(out.contains(pts[1]))
        // Không đoạn nào dài hơn ngưỡng quá nhiều.
        for i in 1..<out.count {
            XCTAssertLessThan(hypot(out[i].x - out[i - 1].x, out[i].y - out[i - 1].y), 60 / 24 * 1.2 + 1.5)
        }
    }

    func testInterpolateLeavesTwoPointsAlone() {
        let pts = Fixtures.points([(0, 0), (100, 0)])
        XCTAssertEqual(InkMath.interpolate(pts), pts)
    }

    func testPressureCurveMonotonicAndBounded() {
        for sensitivity in [0.0, 0.3, 0.5, 1.0] {
            var curve = PressureCurve()
            curve.sensitivity = sensitivity
            let lo = 1 - curve.thinSwing * sensitivity
            let hi = 1 + curve.maxSwing * sensitivity
            var prev = -CGFloat.infinity
            for k in 0...120 {
                let f = curve.widthFactor(forPressure: Double(k) / 100)   // cả giá trị > 1 và 0
                XCTAssertGreaterThanOrEqual(f, prev - 1e-9)
                XCTAssertGreaterThanOrEqual(f, CGFloat(lo) - 1e-9)
                XCTAssertLessThanOrEqual(f, CGFloat(hi) + 1e-9)
                prev = f
            }
        }
        XCTAssertEqual(PressureCurve().widthFactor(forPressure: -1), PressureCurve().widthFactor(forPressure: 0))
    }
}
