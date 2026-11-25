import XCTest
@testable import InkNoteCore

/// Lập lịch render PDF khi cuộn: trang cần đọc trước, chọn bucket, ưu tiên và song song.
final class PrefetchPlanTests: XCTestCase {
    func testScrollingDownPrefetchesAheadNearestFirstThenBehind() {
        XCTAssertEqual(RenderScheduler.pagesToPrefetch(visible: 5..<7, window: 3..<9, direction: 1, limit: 10), [7, 8, 4, 3])
    }

    func testScrollingUpPrefetchesAboveFirst() {
        XCTAssertEqual(RenderScheduler.pagesToPrefetch(visible: 5..<7, window: 3..<9, direction: -1, limit: 10), [4, 3, 7, 8])
    }

    func testAtRestAlternatesByDistance() {
        XCTAssertEqual(RenderScheduler.pagesToPrefetch(visible: 5..<7, window: 3..<10, direction: 0, limit: 10), [7, 4, 8, 3, 9])
    }

    func testLimitKeepsTheMostUrgentPages() {
        XCTAssertEqual(RenderScheduler.pagesToPrefetch(visible: 5..<7, window: 0..<20, direction: 1, limit: 3), [7, 8, 9])
        XCTAssertEqual(RenderScheduler.pagesToPrefetch(visible: 5..<7, window: 0..<20, direction: 1, limit: 0), [])
    }

    func testNeverIncludesVisiblePagesOrPagesOutsideTheWindow() {
        let r = RenderScheduler.pagesToPrefetch(visible: 0..<2, window: 0..<4, direction: -1, limit: 10)
        XCTAssertEqual(r, [2, 3], "không có trang nào phía trên trang 0")
        XCTAssertEqual(RenderScheduler.pagesToPrefetch(visible: 0..<4, window: 0..<4, direction: 1, limit: 10), [])
        XCTAssertEqual(RenderScheduler.pagesToPrefetch(visible: 3..<3, window: 2..<5, direction: 1, limit: 10), [3, 4, 2],
                       "khoảng thấy rỗng (giữa hai trang): vẫn tính theo vị trí")
    }
}

final class BucketSelectionTests: XCTestCase {
    private let a4 = CGSize(width: 595, height: 842)

    /// Bucket không bao giờ thấp hơn mật độ cần (khi không bị giới hạn điểm ảnh) và chỉ dư tối đa ~1/3
    /// (dưới mật độ 1, nơi ảnh vốn nhỏ, tối đa 1.5×).
    func testBucketOvershootIsBounded() {
        let maxPixels = PDFRenderService.maxPixels
        var worst: (ratio: CGFloat, d: CGFloat, b: CGFloat) = (0, 0, 0)
        var problems: [String] = []
        for i in 50...800 {
            let d = CGFloat(i) / 100
            let b = PDFRenderService.bucket(forDensity: d, pageSize: a4, maxPixels: maxPixels)
            if a4.width * b * a4.height * b > CGFloat(maxPixels) { problems.append("d=\(d): vượt giới hạn điểm ảnh") }
            guard a4.width * d * a4.height * d <= CGFloat(maxPixels) else { continue }
            if b < d { problems.append("d=\(d) → \(b): kém nét hơn mức cần") }
            if b / d > (d >= 1 ? 1.34 : 1.5) { problems.append("d=\(d) → \(b)") }
            if d >= 1, b / d > worst.ratio { worst = (b / d, d, b) }
        }
        XCTAssertEqual(problems, [], "lấy mẫu dư quá nhiều/kém nét (\(problems.count) mật độ); tệ nhất \(worst)")
    }

    func testScrollingCapsPixelCountButRestDoesNot() {
        for needed: CGFloat in [1, 2, 2.6, 3.5, 5, 8] {
            let moving = PDFRenderService.targetBucket(needed: needed, pageSize: a4, scrolling: true)
            let rest = PDFRenderService.targetBucket(needed: needed, pageSize: a4, scrolling: false)
            XCTAssertLessThanOrEqual(a4.width * moving * a4.height * moving, CGFloat(PDFRenderService.scrollingMaxPixels), "needed=\(needed)")
            XCTAssertEqual(rest, PDFRenderService.bucket(forDensity: needed, pageSize: a4, maxPixels: PDFRenderService.maxPixels))
            XCTAssertLessThanOrEqual(moving, rest)
        }
        // Khổ vừa màn hình retina (~1.6 × 2): không bị giới hạn khi cuộn → cùng một bitmap lúc cuộn và lúc dừng.
        XCTAssertEqual(PDFRenderService.targetBucket(needed: 3.2, pageSize: a4, scrolling: true),
                       PDFRenderService.targetBucket(needed: 3.2, pageSize: a4, scrolling: false))
    }

    /// Lúc dừng: bitmap hiển thị phải đủ nét cho mật độ cần (không còn chấp nhận kém 25% như trước).
    func testNeedsRenderKeepsRestImageSharp() {
        XCTAssertTrue(PDFRenderService.needsRender(displayed: nil, needed: 2, target: 2))
        XCTAssertTrue(PDFRenderService.needsRender(displayed: 0.25, needed: 2, target: 2), "ảnh xem trước luôn cần thay")
        XCTAssertTrue(PDFRenderService.needsRender(displayed: 2, needed: 2.4, target: 2.5))
        XCTAssertFalse(PDFRenderService.needsRender(displayed: 2.5, needed: 2.4, target: 2.5))
        XCTAssertFalse(PDFRenderService.needsRender(displayed: 4, needed: 2.4, target: 2.5), "đủ nét: không render lại")
        XCTAssertTrue(PDFRenderService.needsRender(displayed: 8, needed: 2, target: 2), "dư quá nhiều sau khi thu nhỏ")
        // Đang cuộn ở độ phóng lớn: bucket bị giới hạn (3) là đủ; dừng lại thì cần bucket thật (5).
        XCTAssertFalse(PDFRenderService.needsRender(displayed: 3, needed: 5, target: 3))
        XCTAssertTrue(PDFRenderService.needsRender(displayed: 3, needed: 5, target: 5))
    }
}

final class PageImageCacheTests: XCTestCase {
    private func image(_ w: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: w, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return ctx.makeImage()!
    }

    func testEvictsLeastRecentlyUsedFirst() {
        let img = image(16)
        let cost = img.bytesPerRow * img.height
        let cache = PageImageCache(costLimit: cost * 3)
        let keys = (0..<4).map { PDFPageKey(folder: URL(fileURLWithPath: "/tmp"), asset: "a.pdf", index: $0) }
        for k in keys.prefix(3) { cache.insert(img, for: k, bucket: 2) }
        XCTAssertNotNil(cache.image(keys[0], bucket: 2))   // dùng lại trang 0 → trang 1 thành cũ nhất
        cache.insert(img, for: keys[3], bucket: 2)
        XCTAssertNotNil(cache.image(keys[0], bucket: 2))
        XCTAssertNil(cache.image(keys[1], bucket: 2), "trang ít dùng gần đây nhất bị bỏ")
        XCTAssertNotNil(cache.image(keys[2], bucket: 2))
        XCTAssertNotNil(cache.image(keys[3], bucket: 2))
        XCTAssertLessThanOrEqual(cache.totalCost, cost * 3)
    }

    func testTrimDropsOldestDownToTheTarget() {
        let img = image(16)
        let cost = img.bytesPerRow * img.height
        let cache = PageImageCache(costLimit: cost * 10)
        let keys = (0..<6).map { PDFPageKey(folder: URL(fileURLWithPath: "/tmp"), asset: "a.pdf", index: $0) }
        for k in keys { cache.insert(img, for: k, bucket: 1) }
        cache.trim(toCost: cost * 2)
        XCTAssertEqual(cache.totalCost, cost * 2)
        XCTAssertNotNil(cache.image(keys[5], bucket: 1))
        XCTAssertNil(cache.image(keys[0], bucket: 1))
    }
}

/// Render thật trên PDF nặng (nhiều nét cong) để thấy rõ thứ tự và độ song song.
final class RenderPriorityAndParallelismTests: XCTestCase {
    private let size = CGSize(width: 595, height: 842)

    private func heavyAssets(pages: Int) throws -> (AssetStore, String, URL) {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Fixtures.heavyPDF(pages: pages, size: size), ext: "pdf")
        return (assets, name, dir)
    }

    func testVisibleRequestAmongQueuedPrefetchesIsNotStarved() async throws {
        let (assets, name, dir) = try heavyAssets(pages: 11)
        let svc = PDFRenderService(concurrency: 2)
        let log = OrderLog()
        let exp = expectation(description: "all")
        exp.expectedFulfillmentCount = 11
        for i in 0..<10 {
            svc.request(PDFPageKey(folder: dir, asset: name, index: i), pageSize: size, assets: assets, density: 2,
                        priority: .prefetch) { _, _ in log.append("p\(i)"); exp.fulfill() }
        }
        try await Task.sleep(nanoseconds: 5_000_000)
        svc.request(PDFPageKey(folder: dir, asset: name, index: 10), pageSize: size, assets: assets, density: 2,
                    priority: .visible) { img, _ in XCTAssertNotNil(img); log.append("v"); exp.fulfill() }
        await fulfillment(of: [exp], timeout: 120)
        let order = log.items
        let at = try XCTUnwrap(order.firstIndex(of: "v"))
        // Chỉ các prefetch đã chạy trước khi yêu cầu hiển thị tới (tối đa concurrency − 1 = 1) được xong trước nó.
        XCTAssertLessThanOrEqual(at, 1, "thứ tự hoàn tất: \(order)")
    }

    func testParallelRendersOfOneAssetAreFasterThanSerial() async throws {
        let data = Fixtures.heavyPDF(pages: 6, size: size)
        func elapsed(concurrency: Int) async throws -> Double {
            let dir = tempDir()
            let assets = AssetStore(notebookFolder: dir)
            let name = try assets.add(data: data, ext: "pdf")
            let svc = PDFRenderService(concurrency: concurrency)
            let start = Date()
            await withTaskGroup(of: Void.self) { g in
                for i in 0..<6 {
                    g.addTask {
                        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                            svc.request(PDFPageKey(folder: dir, asset: name, index: i), pageSize: self.size, assets: assets,
                                        density: 2, priority: .visible) { _, _ in c.resume() }
                        }
                    }
                }
            }
            XCTAssertEqual(svc.renderCount, 6)
            return Date().timeIntervalSince(start)
        }
        _ = try await elapsed(concurrency: 1)   // làm nóng CoreGraphics
        let serial = try await elapsed(concurrency: 1)
        let parallel = try await elapsed(concurrency: 3)
        XCTAssertLessThan(parallel, serial * 0.7, "song song \(parallel)s vs tuần tự \(serial)s")
    }

    /// Cuộn qua ~24 trang rồi cuộn lại: tất cả vẫn trong cache ở mật độ vừa màn hình retina, không render lại.
    func testCacheHoldsAScrollBackWindowAtFitWidthDensity() async throws {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Fixtures.pdf(pages: 24, size: size), ext: "pdf")
        let svc = PDFRenderService()
        for i in 0..<24 {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                svc.request(PDFPageKey(folder: dir, asset: name, index: i), pageSize: size, assets: assets, density: 2.2,
                            priority: .visible) { _, _ in c.resume() }
            }
        }
        let rendered = svc.renderCount
        for i in 0..<24 {
            let best = svc.bestAvailable(PDFPageKey(folder: dir, asset: name, index: i), density: 2.2)
            XCTAssertNotNil(best, "trang \(i) bị đẩy khỏi cache")
            XCTAssertFalse(PDFRenderService.needsRender(displayed: best?.scale, needed: 2.2, target: 2.5), "trang \(i)")
        }
        XCTAssertEqual(svc.renderCount, rendered)
    }
}

final class OrderLog: @unchecked Sendable {
    private let l = NSLock(); private var a: [String] = []
    func append(_ s: String) { l.lock(); a.append(s); l.unlock() }
    var items: [String] { l.lock(); defer { l.unlock() }; return a }
}

extension Fixtures {
    /// PDF vector nặng: mỗi trang hàng chục nghìn đường cong (render vài chục ms ở mật độ 2).
    static func heavyPDF(pages: Int, size: CGSize, curves: Int = 8_000) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        var rng = SeededRNG(seed: 7)
        for _ in 0..<pages {
            ctx.beginPDFPage(nil)
            ctx.setLineWidth(0.7)
            for i in 0..<curves {
                let x = CGFloat.random(in: 0...size.width, using: &rng), y = CGFloat.random(in: 0...size.height, using: &rng)
                ctx.move(to: CGPoint(x: x, y: y))
                ctx.addCurve(to: CGPoint(x: x + .random(in: -20...20, using: &rng), y: y + .random(in: -20...20, using: &rng)),
                             control1: CGPoint(x: x + 9, y: y - 7), control2: CGPoint(x: x - 6, y: y + 11))
                if i % 500 == 499 {
                    ctx.setStrokeColor(red: .random(in: 0...1, using: &rng), green: 0.3, blue: 0.5, alpha: 0.8)
                    ctx.strokePath()
                }
            }
            ctx.strokePath()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
}

/// Ảnh xem trước cho các trang không có view (thu nhỏ nhiều): có giới hạn số yêu cầu, huỷ trang đã ra khỏi khung nhìn.
final class PlaceholderPreviewPlanTests: XCTestCase {
    func testStartsOnlyUpToTheLimit() {
        let p = RenderScheduler.placeholderPreviews(inFlight: [], needed: Array(0..<300), limit: 4)
        XCTAssertEqual(p.start, [0, 1, 2, 3])
        XCTAssertEqual(p.cancel, [])
    }

    func testCancelsPagesNoLongerNeededAndRefillsInOrder() {
        let p = RenderScheduler.placeholderPreviews(inFlight: [1, 2, 3], needed: [3, 4, 5, 6], limit: 3)
        XCTAssertEqual(Set(p.cancel), [1, 2])
        XCTAssertEqual(p.start, [4, 5], "3 vẫn đang bay; thêm tới đủ giới hạn")
    }

    func testNothingToDoWhenEverythingIsInFlight() {
        let p = RenderScheduler.placeholderPreviews(inFlight: [7, 8], needed: [7, 8, 9], limit: 2)
        XCTAssertEqual(p.cancel, [])
        XCTAssertEqual(p.start, [])
    }
}
