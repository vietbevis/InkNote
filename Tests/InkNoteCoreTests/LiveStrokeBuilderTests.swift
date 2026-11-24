import XCTest
@testable import InkNoteCore

final class LiveStrokeBuilderTests: XCTestCase {
    private func randomPoints(_ n: Int, seed: UInt64 = 7) -> [InkPoint] {
        var rng = SeededRNG(seed: seed)
        var x: CGFloat = 300, y: CGFloat = 400
        return (0..<n).map { _ in
            x += CGFloat.random(in: -8...8, using: &rng)
            y += CGFloat.random(in: -8...8, using: &rng)
            return InkPoint(x: x, y: y, pressure: CGFloat.random(in: 0.3...1.8, using: &rng))
        }
    }

    func testBoundsContainAllPoints() {
        let b = LiveStrokeBuilder(kind: .pen, width: 3)
        for p in randomPoints(500) { _ = b.append(p) }
        XCTAssertEqual(b.points.count, 500)
        for p in b.points { XCTAssertTrue(b.bounds.contains(p.cg), "\(p) not in \(b.bounds)") }
    }

    func testDirtyRectCoversNewSegment() {
        let b = LiveStrokeBuilder(kind: .pen, width: 4)
        var prev: InkPoint?
        for p in randomPoints(100) {
            let d = b.append(p)
            XCTAssertTrue(d.contains(p.cg))
            if let prev { XCTAssertTrue(d.contains(prev.cg)) }
            prev = p
        }
    }

    func testHighlighterIsSinglePath() {
        let b = LiveStrokeBuilder(kind: .highlighter, width: 14)
        for p in randomPoints(50) { _ = b.append(p) }
        XCTAssertEqual(b.geometry.buckets.count, 1)
    }

    func testSinglePointDrawsADot() {
        let b = LiveStrokeBuilder(kind: .pen, width: 3)
        _ = b.append(InkPoint(x: 10, y: 10, pressure: 1))
        XCTAssertEqual(b.geometry.buckets.count, 1)
    }

    func testAppendIsLinear() {
        let pts = randomPoints(20_000)
        measure {
            let b = LiveStrokeBuilder(kind: .pen, width: 3)
            for p in pts { _ = b.append(p) }
        }
    }
}
