import XCTest
@testable import InkNoteCore

final class SpatialGridTests: XCTestCase {
    private func bruteForce(_ strokes: [Stroke], _ rect: CGRect) -> [Int] {
        strokes.indices.filter { strokes[$0].bounds.intersects(rect) }
    }

    private func randomStrokes(_ n: Int, seed: UInt64, extent: CGFloat = 4000) -> [Stroke] {
        var rng = SeededRNG(seed: seed)
        return (0..<n).map { _ in
            let x = CGFloat.random(in: -extent / 4...extent, using: &rng)
            let y = CGFloat.random(in: -extent / 4...extent, using: &rng)
            let pts = (0..<Int.random(in: 1...6, using: &rng)).map { _ in
                InkPoint(x: x + CGFloat.random(in: -30...30, using: &rng),
                         y: y + CGFloat.random(in: -30...30, using: &rng), pressure: 1)
            }
            return Stroke(kind: .pen, color: .ink, width: 2, points: pts)
        }
    }

    private func randomRect(_ rng: inout SeededRNG, extent: CGFloat = 4000) -> CGRect {
        CGRect(x: CGFloat.random(in: -500...extent, using: &rng), y: CGFloat.random(in: -500...extent, using: &rng),
               width: CGFloat.random(in: 1...900, using: &rng), height: CGFloat.random(in: 1...900, using: &rng))
    }

    func testQueryMatchesBruteForceOn5kStrokes() {
        let strokes = randomStrokes(5000, seed: 11)
        var grid = SpatialGrid()
        grid.build(from: strokes)
        XCTAssertEqual(grid.count, 5000)
        var rng = SeededRNG(seed: 12)
        for _ in 0..<300 {
            let r = randomRect(&rng)
            let got = grid.query(r)
            XCTAssertEqual(got, got.sorted())
            XCTAssertEqual(Set(got).count, got.count, "không được trùng")
            let filtered = got.filter { strokes[$0].bounds.intersects(r) }
            XCTAssertEqual(filtered, bruteForce(strokes, r))
        }
    }

    func testIncrementalAppendEqualsBuild() {
        let strokes = randomStrokes(800, seed: 21)
        var built = SpatialGrid()
        built.build(from: strokes)
        var inc = SpatialGrid()
        inc.build(from: Array(strokes.prefix(300)))
        for i in 300..<strokes.count { inc.append(index: i, bounds: strokes[i].bounds) }
        var rng = SeededRNG(seed: 22)
        for _ in 0..<100 {
            let r = randomRect(&rng)
            XCTAssertEqual(inc.query(r), built.query(r))
        }
    }

    func testHugeStrokeAndHugeQueryRect() {
        var strokes = randomStrokes(100, seed: 31)
        strokes.append(Fixtures.stroke([(-50_000, -50_000), (50_000, 50_000)]))   // phủ cực nhiều ô
        var grid = SpatialGrid()
        grid.build(from: strokes)
        XCTAssertTrue(grid.query(CGRect(x: 100, y: 100, width: 5, height: 5)).contains(100))
        let all = grid.query(CGRect(x: -1e7, y: -1e7, width: 2e7, height: 2e7))
        XCTAssertEqual(all, bruteForce(strokes, CGRect(x: -1e7, y: -1e7, width: 2e7, height: 2e7)))
        XCTAssertEqual(grid.query(.infinite).count, strokes.count)
        XCTAssertEqual(grid.query(.null), [])
    }

    func testEmptyStrokesAreIgnoredButCounted() {
        let strokes = [Stroke(kind: .pen, color: .ink, width: 2, points: []), Fixtures.stroke([(10, 10), (20, 20)])]
        var grid = SpatialGrid()
        grid.build(from: strokes)
        XCTAssertEqual(grid.count, 2)
        XCTAssertEqual(grid.query(CGRect(x: 0, y: 0, width: 100, height: 100)), [1])
    }

    func testEmptyGrid() {
        var grid = SpatialGrid()
        grid.build(from: [])
        XCTAssertEqual(grid.query(CGRect(x: 0, y: 0, width: 10, height: 10)), [])
    }

    func testPerformanceBuildAndQuery50k() {
        let strokes = randomStrokes(50_000, seed: 41, extent: 20_000)
        var rng = SeededRNG(seed: 42)
        let rects = (0..<200).map { _ in randomRect(&rng, extent: 20_000) }
        measure {
            var grid = SpatialGrid()
            grid.build(from: strokes)
            var total = 0
            for r in rects { total += grid.query(r).count }
            XCTAssertGreaterThan(total, 0)
        }
    }

    func testSnapshotQueriedConcurrentlyWhileOwnerAppends() {
        let strokes = randomStrokes(5000, seed: 41)
        var owner = SpatialGrid()
        owner.build(from: strokes)
        let snapshot = owner                      // bản sao giá trị
        var rng = SeededRNG(seed: 42)
        let rects = (0..<200).map { _ in randomRect(&rng) }
        let expected = rects.map { bruteForce(strokes, $0) }
        let failures = LockedCounter()
        let done = expectation(description: "queries")
        done.expectedFulfillmentCount = 8
        for t in 0..<8 {
            DispatchQueue.global().async {
                for round in 0..<5 {
                    for (i, r) in rects.enumerated() where (i + t + round) % 2 == 0 {
                        let got = snapshot.query(r)
                        let want = expected[i]
                        // snapshot là ứng viên: phải chứa mọi nét thật sự giao, tăng dần, không trùng
                        if !Set(want).isSubset(of: Set(got)) || got != got.sorted() || Set(got).count != got.count {
                            failures.increment()
                        }
                    }
                }
                done.fulfill()
            }
        }
        // Trong lúc đó chủ sở hữu thêm nét vào bản của mình.
        var extra = strokes
        for _ in 0..<2000 {
            let s = Fixtures.randomStroke(&rng)
            owner.append(index: extra.count, bounds: s.bounds)
            extra.append(s)
        }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(failures.value, 0)
        XCTAssertEqual(snapshot.count, 5000)
        XCTAssertEqual(owner.count, 7000)
    }
}

final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func increment() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}
