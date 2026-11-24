import XCTest
@testable import InkNoteCore

final class TileMathTests: XCTestCase {
    func testTileWorldSize() {
        XCTAssertEqual(TileMath.tilePixels, 512)
        XCTAssertEqual(TileMath.tileWorldSize(level: 0), 256)
        XCTAssertEqual(TileMath.tileWorldSize(level: 3), 32)
        XCTAssertEqual(TileMath.tileWorldSize(level: -2), 1024)
    }

    func testLevelNeverUpscales() {
        // Mật độ pixel của tile (512 px / tileWorld) ≥ mật độ hiển thị (zoom × backing).
        for backing in [1, 2] as [CGFloat] {
            var z: CGFloat = 0.05
            while z <= 8 {
                let l = TileMath.level(forZoom: z, backingScale: backing)
                let density = CGFloat(TileMath.tilePixels) / TileMath.tileWorldSize(level: l)
                XCTAssertGreaterThanOrEqual(density + 1e-9, z * backing, "z \(z) b \(backing)")
                if l > TileMath.minLevel {
                    // ... và không dư quá 2 lần (mức thấp hơn một bậc sẽ bị phóng to).
                    XCTAssertLessThan(density / 2, z * backing + 1e-9)
                }
                z *= 1.07
            }
        }
    }

    func testLevelMonotonic() {
        var last = Int.min
        var z: CGFloat = 0.01
        while z < 20 {
            let l = TileMath.level(forZoom: z, backingScale: 2)
            XCTAssertGreaterThanOrEqual(l, last)
            XCTAssertTrue((TileMath.minLevel...TileMath.maxLevel).contains(l))
            last = l
            z *= 1.05
        }
        XCTAssertEqual(TileMath.level(forZoom: 1, backingScale: 2), 0)
        XCTAssertEqual(TileMath.level(forZoom: 1000, backingScale: 2), TileMath.maxLevel)
        XCTAssertEqual(TileMath.level(forZoom: .nan, backingScale: 2), 0)
    }

    func testTilesCoverRectExactly() {
        var rng = SeededRNG(seed: 3)
        for _ in 0..<300 {
            let level = Int.random(in: -6...3, using: &rng)
            let r = CGRect(x: .random(in: -50_000...50_000, using: &rng), y: .random(in: -50_000...50_000, using: &rng),
                           width: .random(in: 0.5...3000, using: &rng), height: .random(in: 0.5...3000, using: &rng))
            let keys = TileMath.tiles(covering: r, level: level)
            XCTAssertEqual(Set(keys).count, keys.count, "no duplicates")
            var union = CGRect.null
            for k in keys {
                XCTAssertEqual(k.level, level)
                let wr = TileMath.worldRect(of: k)
                XCTAssertTrue(wr.intersects(r), "every tile intersects")
                union = union.union(wr)
            }
            XCTAssertTrue(union.contains(r), "union ⊇ rect")
            // Lưới tile liền khối: số tile = nx × ny.
            let s = TileMath.tileWorldSize(level: level)
            XCTAssertEqual(CGFloat(keys.count), (union.width / s).rounded() * (union.height / s).rounded())
        }
    }

    func testTileKeysAlignToGrid() {
        let k = TileKey(level: 1, tx: -3, ty: 2)
        XCTAssertEqual(TileMath.worldRect(of: k), CGRect(x: -384, y: 256, width: 128, height: 128))
        XCTAssertEqual(TileMath.tiles(covering: CGRect(x: -384, y: 256, width: 128, height: 128), level: 1), [k])
    }

    func testDegenerateRects() {
        XCTAssertEqual(TileMath.tiles(covering: .null, level: 0), [])
        XCTAssertEqual(TileMath.tiles(covering: .infinite, level: 0), [])
        XCTAssertEqual(TileMath.tiles(covering: CGRect(x: 10, y: 10, width: 0, height: 0), level: 0),
                       [TileKey(level: 0, tx: 0, ty: 0)])
    }
}
