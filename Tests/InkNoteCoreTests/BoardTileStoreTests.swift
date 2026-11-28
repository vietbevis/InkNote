import XCTest
@testable import InkNoteCore

final class BoardTileStoreTests: XCTestCase {
    // MARK: helpers

    private func board(_ strokes: [Stroke], elements: [PageElement] = []) -> Page {
        Page(size: Page.whiteboardNominalSize, background: .paper(.dotted), strokes: strokes, elements: elements)
    }

    private func snapshot(_ page: Page, version: Int = 1) -> BoardSnapshot {
        var g = SpatialGrid()
        g.build(from: page.strokes)
        return BoardSnapshot(page: page, index: g, assets: AssetStore(notebookFolder: tempDir()), version: version)
    }

    /// Gửi yêu cầu và chờ tới khi mọi khoá trong `wait` đã được cài ảnh mới.
    private func render(_ store: BoardTileStore, _ keys: [TileKey], _ snap: BoardSnapshot,
                        wait: Set<TileKey>? = nil) async {
        let target = wait ?? Set(keys)
        guard !target.isEmpty else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            var remaining = target
            var resumed = false
            store.request(keys, snapshot: snap) { k in
                remaining.remove(k)
                if remaining.isEmpty, !resumed { resumed = true; cont.resume() }
            }
        }
    }

    /// Alpha của pixel tại điểm thế giới `p` trong tile `k`.
    private func alpha(_ img: CGImage, key k: TileKey, world p: CGPoint) -> UInt8 {
        let r = TileMath.worldRect(of: k)
        let d = TileMath.pixelDensity(level: k.level)
        let x = Int((p.x - r.minX) * d), y = Int((p.y - r.minY) * d)
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Ảnh tile: hàng 0 = cạnh trên (y thế giới nhỏ nhất). Dời để pixel (x, y) rơi vào (0, 0).
        ctx.draw(img, in: CGRect(x: -x, y: -(img.height - 1 - y), width: img.width, height: img.height))
        return px[3]
    }

    private let k00 = TileKey(level: 0, tx: 0, ty: 0)

    // MARK: tests

    func testRenderedTileIs512px() async {
        let store = BoardTileStore()
        let snap = snapshot(board([Fixtures.line(from: 20, to: 200, y: 100)]))
        await render(store, [k00], snap)
        let t = store.tile(k00)
        XCTAssertEqual(t?.image.width, 512)
        XCTAssertEqual(t?.image.height, 512)
        XCTAssertEqual(t?.stale, false)
        XCTAssertEqual(t?.version, 1)
        XCTAssertEqual(store.renderCount, 1)
        guard let img = t?.image else { return }
        XCTAssertGreaterThan(alpha(img, key: k00, world: CGPoint(x: 100, y: 100)), 200, "ink drawn")
        XCTAssertEqual(alpha(img, key: k00, world: CGPoint(x: 100, y: 200)), 0, "background is transparent")
    }

    func testFreshTileIsNotRerendered() async {
        let store = BoardTileStore()
        let snap = snapshot(board([Fixtures.line(from: 20, to: 200, y: 100)]))
        await render(store, [k00], snap)
        store.request([k00], snapshot: snapshot(snap.page, version: 2)) { _ in XCTFail("must not render a fresh tile") }
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(store.renderCount, 1)
    }

    /// Review Focus 5: sửa (vd. undo) ở vùng ngoài màn hình → tile bị đánh dấu cũ nhưng vẫn giữ ảnh,
    /// và lần yêu cầu sau dựng lại đúng nội dung mới.
    func testInvalidateMarksStaleButKeepsImage() async {
        let store = BoardTileStore()
        let stroke = Fixtures.line(from: 20, to: 200, y: 100)
        await render(store, [k00], snapshot(board([stroke])))
        store.invalidate(worldRect: stroke.bounds)
        let t = store.tile(k00)
        XCTAssertNotNil(t?.image)
        XCTAssertEqual(t?.stale, true)
        // Undo xoá nét: dựng lại từ snapshot mới → không còn mực.
        await render(store, [k00], snapshot(board([]), version: 2))
        let fresh = store.tile(k00)
        XCTAssertEqual(fresh?.stale, false)
        XCTAssertEqual(fresh?.version, 2)
        XCTAssertEqual(alpha(fresh!.image, key: k00, world: CGPoint(x: 100, y: 100)), 0)
    }

    func testInvalidateMarksAllLevels() async {
        let store = BoardTileStore()
        let snap = snapshot(board([Fixtures.line(from: 20, to: 200, y: 100)]))
        let keys = [k00, TileKey(level: 1, tx: 0, ty: 0), TileKey(level: -1, tx: 0, ty: 0), TileKey(level: 0, tx: 5, ty: 5)]
        await render(store, keys, snap)
        store.invalidate(worldRect: CGRect(x: 90, y: 90, width: 20, height: 20))
        XCTAssertEqual(store.tile(keys[0])?.stale, true)
        XCTAssertEqual(store.tile(keys[1])?.stale, true)
        XCTAssertEqual(store.tile(keys[2])?.stale, true)
        XCTAssertEqual(store.tile(keys[3])?.stale, false, "tile far away untouched")
    }

    /// Một tile đang render khi bị invalidate phải được cài ở trạng thái cũ (stale), không phải "mới".
    func testInvalidateDuringRenderInstallsStale() async {
        let store = BoardTileStore()
        let gate = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        store.beforeRender = { _ in started.signal(); gate.wait() }
        let snap = snapshot(board([Fixtures.line(from: 20, to: 200, y: 100)]))
        let done = Task { await render(store, [k00], snap) }
        blockingWait(started)
        store.invalidate(worldRect: CGRect(x: 0, y: 0, width: 50, height: 50))
        gate.signal()
        await done.value
        XCTAssertEqual(store.tile(k00)?.stale, true)
    }

    /// Job bị huỷ (rời `inflight`) rồi tile bị invalidate trong lúc job vẫn chạy: kết quả không được cài là "mới".
    func testCancelledJobInvalidatedMidRenderIsNotFresh() async {
        let store = BoardTileStore(concurrency: 1)
        let gate = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        store.midRender = { k in if k.tx == 0 { started.signal(); gate.wait() } }
        let snap = snapshot(board([Fixtures.line(from: 20, to: 200, y: 100)]))
        let b = TileKey(level: 0, tx: 5, ty: 0)
        store.request([k00], snapshot: snap) { _ in }
        blockingWait(started)
        store.request([b], snapshot: snap) { _ in }          // k00 rời tập mong muốn → rời inflight
        store.invalidate(worldRect: CGRect(x: 0, y: 0, width: 50, height: 50))
        gate.signal()
        for _ in 0..<100 where store.pendingCount > 0 || store.renderCount < 2 {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let t = store.tile(k00)
        XCTAssertNotNil(t)
        XCTAssertEqual(t?.stale, true, "tile cũ không được cài như mới")
    }

    func testPlaceholderUsesCoarserLevel() async {
        let store = BoardTileStore()
        let snap = snapshot(board([Fixtures.line(from: 20, to: 200, y: 100)]))
        await render(store, [k00], snap)
        let child = TileKey(level: 1, tx: 1, ty: 1)   // thế giới (128,128)-(256,256)
        let ph = store.placeholder(for: child)
        XCTAssertNotNil(ph)
        XCTAssertTrue(ph?.image === store.tile(k00)?.image)
        XCTAssertEqual(ph?.sourceRect, CGRect(x: 256, y: 256, width: 256, height: 256))
        XCTAssertEqual(ph?.worldRect, TileMath.worldRect(of: child))
        // Hai cấp: tile cấp 2 (3,0) = thế giới (192,0)-(256,64) → pixel (384,0,128,128) của tile cấp 0.
        XCTAssertEqual(store.placeholder(for: TileKey(level: 2, tx: 3, ty: 0))?.sourceRect,
                       CGRect(x: 384, y: 0, width: 128, height: 128))
        XCTAssertNil(store.placeholder(for: TileKey(level: 1, tx: 2, ty: 0)), "outside the cached parent")
    }

    func testPlaceholdersFallBackToFinerLevel() async {
        let store = BoardTileStore()
        let snap = snapshot(board([Fixtures.line(from: 20, to: 200, y: 100)]))
        let children = [TileKey(level: 1, tx: 0, ty: 0), TileKey(level: 1, tx: 1, ty: 0), TileKey(level: 1, tx: 0, ty: 1)]
        await render(store, children, snap)
        let phs = store.placeholders(for: k00)
        XCTAssertEqual(phs.count, 3)
        XCTAssertEqual(Set(phs.map { "\($0.worldRect)" }), Set(children.map { "\(TileMath.worldRect(of: $0))" }))
        XCTAssertTrue(phs.allSatisfy { $0.sourceRect == CGRect(x: 0, y: 0, width: 512, height: 512) })
    }

    func testRetainOnlyEvicts() async {
        let store = BoardTileStore()
        let snap = snapshot(board([]))
        let keys = (0..<4).map { TileKey(level: 0, tx: $0, ty: 0) }
        await render(store, keys, snap)
        store.retainOnly(Set(keys.prefix(2)))
        XCTAssertNotNil(store.tile(keys[0]))
        XCTAssertNotNil(store.tile(keys[1]))
        XCTAssertNil(store.tile(keys[2]))
        XCTAssertNil(store.tile(keys[3]))
        XCTAssertEqual(store.cachedBytes, 2 * 512 * 512 * 4)
    }

    func testRetainOnlyCanKeepPlaceholderLevels() async {
        let store = BoardTileStore()
        let snap = snapshot(board([]))
        let coarse = TileKey(level: -1, tx: 0, ty: 0), far = TileKey(level: -1, tx: 9, ty: 9)
        await render(store, [coarse, far, k00], snap)
        store.retainOnly([k00], keepingOtherLevelsIntersecting: CGRect(x: 0, y: 0, width: 300, height: 300))
        XCTAssertNotNil(store.tile(k00))
        XCTAssertNotNil(store.tile(coarse))
        XCTAssertNil(store.tile(far))
    }

    func testByteLimitEvictsLeastRecentlyUsed() async {
        let tileBytes = 512 * 512 * 4
        let store = BoardTileStore(cacheBytes: tileBytes * 3, concurrency: 1)   // thứ tự cài cố định
        let snap = snapshot(board([]))
        let keys = (0..<5).map { TileKey(level: 0, tx: $0, ty: 0) }
        await render(store, Array(keys.prefix(3)), snap)
        _ = store.tile(keys[0])          // dùng lại → mới nhất
        await render(store, [keys[3]], snap)
        XCTAssertNil(store.tile(keys[1]), "LRU evicted")
        XCTAssertNotNil(store.tile(keys[0]))
        XCTAssertLessThanOrEqual(store.cachedBytes, tileBytes * 3)
    }

    func testRequestCancelsTilesNotInLatestSet() async {
        let store = BoardTileStore(concurrency: 1)
        let gate = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        store.beforeRender = { k in if k.tx == 0 { started.signal(); gate.wait() } }
        let snap = snapshot(board([]))
        let a = TileKey(level: 0, tx: 0, ty: 0), b = TileKey(level: 0, tx: 1, ty: 0)
        let c = TileKey(level: 0, tx: 2, ty: 0), d = TileKey(level: 0, tx: 3, ty: 0)
        store.request([a, b, c], snapshot: snap) { _ in }
        blockingWait(started)
        let done = Task { await render(store, [d], snap) }   // b và c rời khỏi tập mong muốn → huỷ
        gate.signal()
        await done.value
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(store.tile(b))
        XCTAssertNil(store.tile(c))
        XCTAssertNotNil(store.tile(d))
        XCTAssertLessThanOrEqual(store.renderCount, 2)
    }

    func testRequestKeepsQueuedJobsInKeepSetInsteadOfCancelling() async {
        let store = BoardTileStore(concurrency: 1)
        let gate = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        store.beforeRender = { k in if k.tx == 0 { started.signal(); gate.wait() } }
        let snap = snapshot(board([]))
        let a = TileKey(level: 0, tx: 0, ty: 0), b = TileKey(level: 0, tx: 1, ty: 0)
        let c = TileKey(level: 0, tx: 2, ty: 0), d = TileKey(level: 0, tx: 3, ty: 0)
        store.request([a, b, c], snapshot: snap) { _ in }
        blockingWait(started)
        // b vẫn trong vùng giữ (pan liên tục, vừa ra khỏi tập xin): hạ mức, không huỷ. c ra ngoài: huỷ.
        store.request([TileRequest(d, .visible)], keep: [b, d], snapshot: snap) { _ in }
        gate.signal()
        for _ in 0..<100 where store.pendingCount > 0 { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNotNil(store.tile(b), "job trong vùng giữ vẫn chạy (mức thấp nhất)")
        XCTAssertNil(store.tile(c))
        XCTAssertNotNil(store.tile(d))
    }

    func testHigherPriorityRunsFirst() async {
        let store = BoardTileStore(concurrency: 1)
        let gate = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        let order = Locked<[TileKey]>([])
        store.beforeRender = { k in
            order.mutate { $0.append(k) }
            if k == TileKey(level: 0, tx: 0, ty: 0) { started.signal(); gate.wait() }
        }
        let snap = snapshot(board([]))
        let a = TileKey(level: 0, tx: 0, ty: 0), m = TileKey(level: 0, tx: 1, ty: 0)
        let bd = TileKey(level: -2, tx: 0, ty: 0), v = TileKey(level: 0, tx: 2, ty: 0)
        store.request([a], snapshot: snap) { _ in }
        blockingWait(started)
        // Lề xin trước trong danh sách, nhưng ô đang thấy và nền thô gấp hơn → chạy trước.
        store.request([TileRequest(a, .visible), TileRequest(m, .margin), TileRequest(bd, .backdrop), TileRequest(v, .visible)],
                      snapshot: snap) { _ in }
        gate.signal()
        for _ in 0..<100 where store.pendingCount > 0 { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(order.value, [a, v, bd, m])
    }

    func testRequestTouchesFreshTilesSoLRUKeepsWantedOnes() async {
        let store = BoardTileStore(cacheBytes: BoardTileStore.tileBytes * 3, concurrency: 1)
        let snap = snapshot(board([]))
        let keys = (0..<4).map { TileKey(level: 0, tx: $0, ty: 0) }
        await render(store, Array(keys.prefix(3)), snap)
        // keys[0] còn mới và vẫn được xin (vd. nền thô) → được đánh dấu vừa dùng.
        store.request([TileRequest(keys[0], .backdrop)], snapshot: snap) { _ in XCTFail("tile mới không render lại") }
        await render(store, [keys[3]], snap)
        XCTAssertNotNil(store.tile(keys[0]))
        XCTAssertNil(store.tile(keys[1]), "LRU bỏ tile không còn được xin")
        XCTAssertLessThanOrEqual(store.cachedBytes, BoardTileStore.tileBytes * 3)
    }

    func testRetainOnlyKeepsExplicitBackdropAndDropsOtherBackdropTiles() async {
        let store = BoardTileStore()
        let snap = snapshot(board([]))
        let fine = TileKey(level: 0, tx: 0, ty: 0)
        let b0 = TileKey(level: -2, tx: 0, ty: 0), b1 = TileKey(level: -2, tx: -1, ty: 0)
        let old = TileKey(level: -1, tx: 0, ty: 0)   // cấp cũ giao khung nhìn: ảnh thay thế
        await render(store, [fine, b0, b1, old], snap)
        store.retainOnly([fine, b0], keepingOtherLevelsIntersecting: CGRect(x: -10, y: 0, width: 300, height: 300))
        XCTAssertNotNil(store.tile(fine))
        XCTAssertNotNil(store.tile(b0))
        XCTAssertNil(store.tile(b1), "cấp nền thô chỉ giữ đúng các khoá được liệt kê")
        XCTAssertNotNil(store.tile(old))
        // Ô cấp 1 chưa có → ảnh thay thế lấy từ cấp thô hơn gần nhất đang có (cấp −1, rồi nền thô −2).
        XCTAssertNotNil(store.placeholder(for: TileKey(level: 1, tx: 1, ty: 1)))
    }

    func testDefaultConcurrencyLeavesHeadroom() {
        let n = ProcessInfo.processInfo.activeProcessorCount
        XCTAssertEqual(BoardTileStore.defaultConcurrency, min(8, max(2, n - 2)))
        XCTAssertEqual(BoardTileStore().concurrency, BoardTileStore.defaultConcurrency)
        XCTAssertEqual(BoardTileStore().capacityTiles, 320)
    }

    // MARK: pending overlay

    func testPendingRegionStaysUntilCoveringTilesAreFresh() async {
        let store = BoardTileStore()
        var pending = PendingRegions()
        let stroke = Fixtures.line(from: 20, to: 200, y: 100)
        await render(store, [k00, TileKey(level: 0, tx: 1, ty: 0)], snapshot(board([]), version: 1))
        // Nét mới (revision 2) → tile cũ, vùng chờ được vẽ vector.
        store.invalidate(worldRect: stroke.bounds)
        pending.add(stroke.bounds, version: 2)
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let fresh: (TileKey, Int) -> Bool = { k, v in
            guard let t = store.tile(k) else { return false }
            return !t.stale && t.version >= v
        }
        pending.prune(level: 0, visible: visible, isFresh: fresh)
        XCTAssertEqual(pending.regions(intersecting: visible), [stroke.bounds])
        await render(store, [k00], snapshot(board([stroke]), version: 2))
        pending.prune(level: 0, visible: visible, isFresh: fresh)
        XCTAssertTrue(pending.regions(intersecting: visible).isEmpty)
    }

    func testPendingRegionsAreBounded() {
        var pending = PendingRegions(limit: 8)
        for i in 0..<20 { pending.add(CGRect(x: CGFloat(i) * 10, y: 0, width: 5, height: 5), version: i) }
        XCTAssertEqual(pending.count, 8)
        XCTAssertEqual(pending.regions(intersecting: .infinite).first?.minX, 120, "oldest dropped")
        pending.add(.null, version: 99)
        XCTAssertEqual(pending.count, 8)
    }

    // MARK: LOD + perf

    func testMinStrokeScreenSizeSkipsTinyStrokes() {
        let tiny = Fixtures.stroke([(50, 50), (50.5, 50)], width: 1)   // bounds ≈ 5 pt
        let page = board([tiny])
        func ink(_ o: RenderOptions) -> Int {
            let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            var o = o
            o.drawBackground = false
            o.clipToPage = false
            PageRenderer.drawPage(page, in: ctx, assets: nil, options: o)
            let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
            return (0..<(100 * 100)).reduce(0) { $0 + (data[$1 * 4 + 3] > 0 ? 1 : 0) }
        }
        var o = RenderOptions()
        XCTAssertGreaterThan(ink(o), 0)
        o.scale = 0.1          // 5 pt × 0.1 = 0.5 px trên màn hình
        o.minStrokeScreenSize = 0.75
        XCTAssertEqual(ink(o), 0)
        o.scale = 1
        XCTAssertGreaterThan(ink(o), 0)
    }

    /// Nét nhỏ trên màn hình được vẽ thành polyline thô (không nội suy, không vào cache hình học) — vẫn có mực.
    func testSmallStrokesUseCheapPolyline() {
        let s = Fixtures.stroke([(10, 10), (30, 20), (50, 10), (70, 20)], width: 2)
        let page = board([s])
        let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        var o = RenderOptions()
        o.drawBackground = false
        o.clipToPage = false
        o.scale = 1
        o.simplifyBelowScreenSize = 200
        PageRenderer.drawPage(page, in: ctx, assets: nil, options: o)
        XCTAssertNil(StrokeGeometry.cache.object(forKey: s.id as NSUUID), "no Catmull-Rom geometry built")
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        XCTAssertGreaterThan((0..<(100 * 100)).reduce(0) { $0 + (data[$1 * 4 + 3] > 0 ? 1 : 0) }, 50)
        o.simplifyBelowScreenSize = nil
        PageRenderer.drawPage(page, in: ctx, assets: nil, options: o)
        XCTAssertNotNil(StrokeGeometry.cache.object(forKey: s.id as NSUUID))
    }

    /// Bảng 50k nét: thumbnail (vùng nội dung) phải đủ nhanh để lưu nền không bị nghẽn.
    func testBoardThumbnailOf50kStrokesIsFast() {
        var rng = SeededRNG(seed: 77)
        let strokes = (0..<50_000).map { _ in Fixtures.randomStroke(&rng, in: CGSize(width: 20_000, height: 20_000)) }
        let nb = Notebook(id: UUID(), title: "b", created: Date(), modified: Date(), pages: [board(strokes)], kind: .whiteboard)
        let t0 = CFAbsoluteTimeGetCurrent()
        XCTAssertNotNil(PageRenderer.thumbnailPNG(for: nb, assets: nil, width: 320))
        let dt = CFAbsoluteTimeGetCurrent() - t0
        print("PERF board thumbnail 50k: \(String(format: "%.3f", dt)) s")
        XCTAssertLessThan(dt, 1.0)
    }

    func testRenderTileWith50kStrokes() {
        var rng = SeededRNG(seed: 50)
        var strokes: [Stroke] = []
        strokes.reserveCapacity(50_000)
        for _ in 0..<50_000 { strokes.append(Fixtures.randomStroke(&rng, in: CGSize(width: 5000, height: 5000))) }
        let snap = snapshot(board(strokes))
        let key = TileKey(level: 0, tx: 8, ty: 8)
        XCTAssertGreaterThan(snap.index.query(TileMath.worldRect(of: key)).count, 50)
        var times: [Double] = []
        measure {
            let t0 = CFAbsoluteTimeGetCurrent()
            for _ in 0..<5 { XCTAssertNotNil(BoardTileStore.renderTile(key, snapshot: snap)) }
            times.append((CFAbsoluteTimeGetCurrent() - t0) / 5)
        }
        let avg = times.reduce(0, +) / Double(times.count)
        print("PERF tile render 50k board: \(String(format: "%.2f", avg * 1000)) ms avg")
        XCTAssertLessThan(avg, 0.030)
    }

    func testViewportQueryOn50kBoardIsFast() {
        var rng = SeededRNG(seed: 51)
        var g = SpatialGrid()
        let strokes = (0..<50_000).map { _ in Fixtures.randomStroke(&rng, in: CGSize(width: 20_000, height: 20_000)) }
        g.build(from: strokes)
        let viewport = CGRect(x: 9000, y: 9000, width: 1920, height: 1080)
        var times: [Double] = []
        measure {
            let t0 = CFAbsoluteTimeGetCurrent()
            for _ in 0..<20 { _ = g.query(viewport) }
            times.append((CFAbsoluteTimeGetCurrent() - t0) / 20)
        }
        let avg = times.reduce(0, +) / Double(times.count)
        print("PERF viewport query 50k board: \(String(format: "%.3f", avg * 1000)) ms avg")
        XCTAssertLessThan(avg, 0.002)
    }
}

/// Hộp giá trị có khoá cho test đa luồng.
final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T { lock.lock(); defer { lock.unlock() }; return v }
    func mutate(_ f: (inout T) -> Void) { lock.lock(); f(&v); lock.unlock() }
}

/// Chờ semaphore từ test async: gọi qua hàm đồng bộ, vì `wait()` trực tiếp trong ngữ cảnh async bị Swift 6 cấm.
/// Ở đây chặn luồng là cố ý (job nền đã chạy tới cổng ngay sau đó).
private func blockingWait(_ semaphore: DispatchSemaphore) { semaphore.wait() }
