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

/// Kế hoạch tile bảng trắng: khung nhìn + lề render trước lệch theo hướng pan + nền thô.
final class TilePlannerTests: XCTestCase {
    /// Khung nhìn 1024 × 768 (4 × 3 tile cấp 0, thẳng hàng lưới).
    private let visible = CGRect(x: 0, y: 0, width: 1024, height: 768)

    private func rects(_ keys: [TileKey]) -> [CGRect] { keys.map { TileMath.worldRect(of: $0) } }

    func testAtRestRequestsVisibleCenterOutThenSymmetricMargin() {
        let plan = TilePlanner.plan(visible: visible, level: 0)
        let vis = plan.keys(.visible).filter { $0.level == 0 }
        XCTAssertEqual(Set(vis), Set(TileMath.tiles(covering: visible, level: 0)))
        // Ô giữa trước, ô góc sau.
        let d = vis.map { hypot(TileMath.worldRect(of: $0).midX - 512, TileMath.worldRect(of: $0).midY - 384) }
        XCTAssertEqual(d, d.sorted())
        XCTAssertTrue(plan.keys(.ahead).isEmpty, "đứng yên: không có lề phía trước")
        // Lề 0.5 khung nhìn mỗi phía (≥ 1.5 tile): 512 pt ngang, 384 pt dọc → đủ cả bốn phía.
        let margin = rects(plan.keys(.margin))
        XCTAssertFalse(margin.isEmpty)
        XCTAssertEqual(margin.map(\.minX).min(), -512)
        XCTAssertEqual(margin.map(\.maxX).max(), 1024 + 512)
        XCTAssertEqual(margin.map(\.minY).min(), -512)   // 384 → làm tròn ra tile (256)
        XCTAssertEqual(margin.map(\.maxY).max(), 768 + 512)
        XCTAssertTrue(margin.allSatisfy { !$0.intersects(visible.insetBy(dx: 1, dy: 1)) })
    }

    func testOrderIsBackdropVisibleThenFineVisibleThenBackdropThenMargins() {
        let plan = TilePlanner.plan(visible: visible, level: 0, velocity: CGVector(dx: 3000, dy: 0))
        XCTAssertEqual(plan.backdropLevel, -2)
        let ps = plan.requests.map(\.priority)
        XCTAssertEqual(ps, ps.sorted(), "thứ tự xin theo mức gấp")
        // Đầu danh sách: tile nền thô phủ khung nhìn (một tile phủ 16 ô mịn).
        XCTAssertEqual(plan.requests.first?.key.level, -2)
        XCTAssertEqual(plan.requests.first?.priority, .visible)
        let firstFine = plan.requests.firstIndex { $0.key.level == 0 }!
        XCTAssertTrue(plan.requests[..<firstFine].allSatisfy { $0.key.level == -2 && $0.priority == .visible })
    }

    func testPanVelocityBiasesPrefetchInDirectionOfTravel() {
        let rest = TilePlanner.plan(visible: visible, level: 0)
        let right = TilePlanner.plan(visible: visible, level: 0, velocity: CGVector(dx: 4000, dy: 0))
        let ahead = rects(right.keys(.ahead))
        XCTAssertFalse(ahead.isEmpty)
        XCTAssertTrue(ahead.allSatisfy { $0.minX >= visible.maxX }, "lề phía trước nằm bên phải")
        // Nhìn trước 0.25 s × 4000 pt/s = 1000 pt (kẹp ≤ 1 khung nhìn) + lề 512 pt.
        XCTAssertEqual(ahead.map(\.maxX).max(), 1024 + 512 + 1024)
        XCTAssertGreaterThan(rects(right.keys).map(\.maxX).max()!, rects(rest.keys).map(\.maxX).max()!)
        // Phía sau vẫn có lề (pan đổi chiều không trắng ngay).
        XCTAssertTrue(rects(right.keys(.margin)).contains { $0.maxX <= visible.minX })
        // Lên-trái: lề trước ở phía trên và bên trái.
        let upLeft = TilePlanner.plan(visible: visible, level: 0, velocity: CGVector(dx: -2000, dy: -2000))
        XCTAssertTrue(rects(upLeft.keys(.ahead)).allSatisfy { $0.minX < visible.minX || $0.minY < visible.minY })
    }

    func testLookAheadIsClampedToOneViewport() {
        let plan = TilePlanner.plan(visible: visible, level: 0, velocity: CGVector(dx: 1e7, dy: 0))
        XCTAssertLessThanOrEqual(rects(plan.keys(.ahead)).map(\.maxX).max()!, 1024 + 512 + 1024)
        let nan = TilePlanner.plan(visible: visible, level: 0, velocity: CGVector(dx: CGFloat.nan, dy: 0))
        XCTAssertTrue(nan.keys(.ahead).isEmpty)
    }

    func testBackdropCoversOneViewportAroundAndRetainsTwo() {
        let plan = TilePlanner.plan(visible: visible, level: 0)
        let bd = plan.requests.filter { $0.key.level == -2 }.map(\.key)
        let covered = rects(bd).reduce(CGRect.null) { $0.union($1) }
        XCTAssertTrue(covered.contains(visible.insetBy(dx: -1024, dy: -768)))
        XCTAssertLessThanOrEqual(bd.count, 16, "nền thô rẻ: 1/16 số tile")
        let keep = TileMath.tiles(covering: visible.insetBy(dx: -2048, dy: -1536), level: -2)
        XCTAssertTrue(Set(keep).isSubset(of: plan.retain))
        XCTAssertTrue(Set(plan.keys).isSubset(of: plan.retain))
        // Giữ cấp mịn ±1 khung nhìn.
        XCTAssertTrue(Set(TileMath.tiles(covering: visible.insetBy(dx: -1024, dy: -768), level: 0)).isSubset(of: plan.retain))
    }

    func testZoomingOutUsesCoarserBackdrop() {
        let plan = TilePlanner.plan(visible: visible, level: 0, idealLevel: -2)
        XCTAssertEqual(plan.backdropLevel, -4)
        let zoomingIn = TilePlanner.plan(visible: visible, level: 0, idealLevel: 2)
        XCTAssertEqual(zoomingIn.backdropLevel, -2)
    }

    func testNoBackdropBelowMinLevel() {
        let plan = TilePlanner.plan(visible: visible, level: TileMath.minLevel)
        XCTAssertNil(plan.backdropLevel)
        XCTAssertTrue(plan.keys.allSatisfy { $0.level == TileMath.minLevel })
        let near = TilePlanner.plan(visible: visible, level: TileMath.minLevel + 1)
        XCTAssertEqual(near.backdropLevel, TileMath.minLevel)
    }

    func testTooManyVisibleTilesRequestsOnlyBackdrop() {
        var c = TilePlanner.Config()
        c.visibleCap = 10
        let plan = TilePlanner.plan(visible: visible, level: 0, config: c)   // 12 ô > 10
        XCTAssertTrue(plan.keys.allSatisfy { $0.level == -2 })
        XCTAssertFalse(plan.keys.isEmpty)
    }

    func testFineBudgetTrimsMarginsNeverVisible() {
        var c = TilePlanner.Config()
        c.fineBudget = 20
        let plan = TilePlanner.plan(visible: visible, level: 0, velocity: CGVector(dx: 3000, dy: 0), config: c)
        let fine = plan.requests.filter { $0.key.level == 0 }
        XCTAssertEqual(fine.count, 20)
        XCTAssertEqual(fine.filter { $0.priority == .visible }.count, 12)
        XCTAssertEqual(fine.filter { $0.priority == .ahead }.count, 8, "lề phía trước được ưu tiên hơn lề còn lại")
        c.fineBudget = 5
        XCTAssertEqual(TilePlanner.plan(visible: visible, level: 0, config: c).keys(.visible).filter { $0.level == 0 }.count, 12)
    }

    func testBackdropCapKeepsVisibleBackdropFirst() {
        var c = TilePlanner.Config()
        c.backdropCap = 2
        let plan = TilePlanner.plan(visible: CGRect(x: 100, y: 100, width: 1024, height: 768), level: 0, config: c)
        let bd = plan.requests.filter { $0.key.level == -2 }
        XCTAssertEqual(bd.count, 2)
        XCTAssertTrue(bd.allSatisfy { $0.priority == .visible })
    }

    func testDegenerateVisibleGivesEmptyPlan() {
        XCTAssertTrue(TilePlanner.plan(visible: .null, level: 0).requests.isEmpty)
        XCTAssertTrue(TilePlanner.plan(visible: .infinite, level: 0).requests.isEmpty)
        XCTAssertTrue(TilePlanner.plan(visible: CGRect(x: 0, y: 0, width: 0, height: 10), level: 0).requests.isEmpty)
    }

    func testPlanHasNoDuplicateKeys() {
        let plan = TilePlanner.plan(visible: CGRect(x: -333, y: 77, width: 1500, height: 900), level: 1,
                                    velocity: CGVector(dx: -2500, dy: 1200))
        XCTAssertEqual(plan.keys.count, Set(plan.keys).count)
    }
}

final class PanVelocityTrackerTests: XCTestCase {
    func testSteadyPanConvergesToSpeed() {
        var t = PanVelocityTracker()
        var now: TimeInterval = 100
        for _ in 0..<30 { t.add(CGVector(dx: 25, dy: -10), at: now); now += 1.0 / 60 }
        let v = t.velocity(at: now - 1.0 / 60)
        XCTAssertEqual(v.dx, 1500, accuracy: 15)
        XCTAssertEqual(v.dy, -600, accuracy: 6)
    }

    func testIdleOrResetGivesZero() {
        var t = PanVelocityTracker()
        t.add(CGVector(dx: 10, dy: 0), at: 1)
        t.add(CGVector(dx: 10, dy: 0), at: 1.01)
        XCTAssertGreaterThan(t.velocity(at: 1.02).dx, 0)
        XCTAssertEqual(t.velocity(at: 1.5), .zero, "không pan nữa → đứng yên")
        // Bước đầu sau quãng nghỉ không tính thành vận tốc khổng lồ/nhỏ xíu từ cả quãng nghỉ.
        t.add(CGVector(dx: 500, dy: 0), at: 3)
        XCTAssertEqual(t.velocity(at: 3), .zero)
        t.reset()
        XCTAssertEqual(t.velocity(at: 3), .zero)
    }

    func testFirstSampleOnlySetsTime() {
        var t = PanVelocityTracker()
        t.add(CGVector(dx: 1000, dy: 0), at: 5)
        XCTAssertEqual(t.velocity(at: 5), .zero)
    }
}
