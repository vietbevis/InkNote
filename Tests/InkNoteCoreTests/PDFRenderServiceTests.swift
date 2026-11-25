import XCTest
@testable import InkNoteCore

final class PDFRenderServiceTests: XCTestCase {
    private func makeAssets(pages: Int = 3) throws -> (AssetStore, String, URL) {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Fixtures.pdf(pages: pages, size: CGSize(width: 595, height: 842)), ext: "pdf")
        return (assets, name, dir)
    }

    private func render(_ svc: PDFRenderService, _ key: PDFPageKey, _ assets: AssetStore, density: CGFloat) async -> (CGImage, CGFloat) {
        await withCheckedContinuation { cont in
            svc.request(key, pageSize: CGSize(width: 595, height: 842), assets: assets, density: density, priority: .visible) { img, s in
                cont.resume(returning: (img!, s))
            }
        }
    }

    func testBucketChoosesSmallestBucketAboveDensity() {
        XCTAssertEqual(PDFRenderService.bucket(forDensity: 1.3, pageSize: CGSize(width: 595, height: 842), maxPixels: 16_000_000), 1.5)
        XCTAssertEqual(PDFRenderService.bucket(forDensity: 2, pageSize: CGSize(width: 595, height: 842), maxPixels: 16_000_000), 2)
        // 8 → 32 M điểm ảnh > 16 M: dùng mật độ trần của A4 (√(16 M / 595·842) ≈ 5.65).
        XCTAssertEqual(PDFRenderService.bucket(forDensity: 20, pageSize: CGSize(width: 595, height: 842), maxPixels: 16_000_000), 5.65)
    }

    func testRenderProducesExpectedPixelSizeAndCaches() async throws {
        let (assets, name, dir) = try makeAssets()
        let svc = PDFRenderService()
        let key = PDFPageKey(folder: dir, asset: name, index: 1)
        let (img, scale) = await render(svc, key, assets, density: 1)
        XCTAssertEqual(img.width, 595)
        XCTAssertEqual(scale, 1)
        XCTAssertEqual(svc.renderCount, 1)
        _ = await render(svc, key, assets, density: 1)
        XCTAssertEqual(svc.renderCount, 1)
        XCTAssertEqual(svc.bestAvailable(key)?.scale, 1)
    }

    func testBestAvailableFallsBackToHigherThenLower() async throws {
        let (assets, name, dir) = try makeAssets()
        let svc = PDFRenderService()
        let key = PDFPageKey(folder: dir, asset: name, index: 0)
        XCTAssertNil(svc.bestAvailable(key))
        _ = await render(svc, key, assets, density: 2)
        XCTAssertEqual(svc.bestAvailable(key)?.scale, 2)
    }

    func testConcurrentRequestsForSameKeyRenderOnce() async throws {
        let (assets, name, dir) = try makeAssets()
        let svc = PDFRenderService()
        let key = PDFPageKey(folder: dir, asset: name, index: 2)
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<8 { g.addTask { _ = await self.render(svc, key, assets, density: 1) } }
        }
        XCTAssertEqual(svc.renderCount, 1)
    }

}

final class PDFRenderServiceLookupTests: XCTestCase {
    func testBestAvailablePrefersExactThenHigherThenLower() async throws {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Fixtures.pdf(pages: 1, size: CGSize(width: 595, height: 842)), ext: "pdf")
        let svc = PDFRenderService()
        let key = PDFPageKey(folder: dir, asset: name, index: 0)
        for d: CGFloat in [0.5, 2] {
            _ = await withCheckedContinuation { (c: CheckedContinuation<CGFloat, Never>) in
                svc.request(key, pageSize: CGSize(width: 595, height: 842), assets: assets, density: d, priority: .visible) { _, s in c.resume(returning: s) }
            }
        }
        XCTAssertEqual(svc.bestAvailable(key, density: 2)?.scale, 2)
        XCTAssertEqual(svc.bestAvailable(key, density: 1)?.scale, 2, "ưu tiên bucket cao hơn gần nhất")
        XCTAssertEqual(svc.bestAvailable(key, density: 4)?.scale, 2, "không có cao hơn → thấp hơn tốt nhất")
        XCTAssertEqual(svc.bestAvailable(key, density: 0.5)?.scale, 0.5)
        XCTAssertEqual(svc.bestAvailable(key)?.scale, 2)
    }
}

final class PDFRenderCancellationTests: XCTestCase {
    private let size = CGSize(width: 595, height: 842)

    /// Tạm dừng bộ lập lịch (1 luồng) để huỷ diễn ra trước khi chạy — kết quả xác định. `signal()` cho chạy tiếp.
    private struct Gate { let svc: PDFRenderService; func signal() { svc.isSuspended = false } }
    private func blocked() -> (PDFRenderService, Gate) {
        let svc = PDFRenderService(concurrency: 1)
        svc.isSuspended = true
        return (svc, Gate(svc: svc))
    }

    private func pdfAssets() throws -> (AssetStore, PDFPageKey) {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Fixtures.pdf(pages: 1, size: size), ext: "pdf")
        return (assets, PDFPageKey(folder: dir, asset: name, index: 0))
    }

    func testCancellingOneWaiterKeepsTheOther() async throws {
        let (assets, key) = try pdfAssets()
        let (svc, gate) = blocked()
        async let visible: CGImage? = withCheckedContinuation { c in
            self.token = svc.request(key, pageSize: size, assets: assets, density: 1, priority: .visible) { i, _ in c.resume(returning: i) }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        async let thumb: CGImage? = withCheckedContinuation { c in
            _ = svc.request(key, pageSize: size, assets: assets, density: 1, priority: .thumbnail) { i, _ in c.resume(returning: i) }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        svc.cancel(token!)
        gate.signal()
        let (v, t) = await (visible, thumb)
        XCTAssertNil(v, "waiter đã huỷ nhận nil")
        XCTAssertNotNil(t, "waiter khác vẫn nhận ảnh")
        XCTAssertEqual(svc.renderCount, 1)
    }
    private var token: RenderToken?

    func testCancellingLastWaiterCancelsOperationAndClearsFlight() async throws {
        let (assets, key) = try pdfAssets()
        let (svc, gate) = blocked()
        var tok: RenderToken?
        let nilResult: CGImage?? = await withCheckedContinuation { c in
            tok = svc.request(key, pageSize: size, assets: assets, density: 1, priority: .visible) { i, _ in c.resume(returning: .some(i)) }
            svc.cancel(tok!)
        }
        XCTAssertNil(nilResult!)
        gate.signal()
        svc.waitUntilIdle()
        XCTAssertEqual(svc.renderCount, 0, "op đã bị huỷ, không render")
        // flight được dọn: yêu cầu mới vẫn render được
        let img: CGImage? = await withCheckedContinuation { c in
            _ = svc.request(key, pageSize: size, assets: assets, density: 1, priority: .visible) { i, _ in c.resume(returning: i) }
        }
        XCTAssertNotNil(img)
    }

    func testCompletionRunsExactlyOnceOnCancel() async throws {
        let (assets, key) = try pdfAssets()
        let (svc, gate) = blocked()
        let counter = Counter()
        let tok = svc.request(key, pageSize: size, assets: assets, density: 1, priority: .visible) { _, _ in counter.inc() }
        svc.cancel(tok)
        svc.cancel(tok)
        gate.signal()
        svc.waitUntilIdle()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(counter.value, 1)
    }

    func testUnreadablePDFCompletesEveryWaiterWithNil() async throws {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Data("không phải pdf".utf8), ext: "pdf")
        let key = PDFPageKey(folder: dir, asset: name, index: 0)
        let (svc, gate) = blocked()
        let counter = Counter()
        let exp = expectation(description: "all")
        exp.expectedFulfillmentCount = 3
        for p in [RenderPriority.visible, .thumbnail, .prefetch] {
            _ = svc.request(key, pageSize: size, assets: assets, density: 1, priority: p) { i, _ in
                if i == nil { counter.inc() }; exp.fulfill()
            }
        }
        gate.signal()
        await fulfillment(of: [exp], timeout: 5)
        XCTAssertEqual(counter.value, 3)
    }
}

final class Counter: @unchecked Sendable {
    private let l = NSLock(); private var n = 0
    func inc() { l.lock(); n += 1; l.unlock() }
    var value: Int { l.lock(); defer { l.unlock() }; return n }
}

/// Giới hạn điểm ảnh lúc cuộn phải giữ nguyên tới bitmap thật, và bucket bị giới hạn phải khớp đúng flight đang chạy.
final class PDFRenderScrollCapTests: XCTestCase {
    private let a4 = CGSize(width: 595, height: 842)

    private func pdfAssets() throws -> (AssetStore, PDFPageKey) {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Fixtures.pdf(pages: 1, size: a4), ext: "pdf")
        return (assets, PDFPageKey(folder: dir, asset: name, index: 0))
    }

    func testScrollCappedRequestStaysUnderScrollingPixelLimit() async throws {
        let (assets, key) = try pdfAssets()
        let svc = PDFRenderService()
        // Độ phóng 2.51 trên retina: cần 5.02, lúc cuộn bị giới hạn còn ~4.11 (không phải một bucket chuẩn).
        let target = PDFRenderService.targetBucket(needed: 5.02, pageSize: a4, scrolling: true)
        let (img, bucket): (CGImage?, CGFloat) = await withCheckedContinuation { c in
            svc.request(key, pageSize: a4, assets: assets, density: target,
                        maxPixels: PDFRenderService.scrollingMaxPixels, priority: .visible) { i, b in c.resume(returning: (i, b)) }
        }
        let image = try XCTUnwrap(img)
        XCTAssertEqual(bucket, target, "không được snap lại lên bucket lớn hơn")
        XCTAssertLessThanOrEqual(image.width * image.height, PDFRenderService.scrollingMaxPixels)
    }

    func testVisibleRequestJoinsScrollCappedPrefetchInsteadOfDuplicating() throws {
        let (assets, key) = try pdfAssets()
        let svc = PDFRenderService(concurrency: 1)
        svc.isSuspended = true
        let target = PDFRenderService.targetBucket(needed: 5.02, pageSize: a4, scrolling: true)
        let cap = PDFRenderService.scrollingMaxPixels
        svc.request(key, pageSize: a4, assets: assets, density: target, maxPixels: cap, priority: .prefetch) { _, _ in }
        XCTAssertTrue(svc.isRendering(key, bucket: target), "view hỏi đúng bucket đích → phải thấy prefetch đang bay")
        svc.request(key, pageSize: a4, assets: assets, density: target, maxPixels: cap, priority: .visible) { _, _ in }
        svc.isSuspended = false
        svc.waitUntilIdle()
        XCTAssertEqual(svc.renderCount, 1, "một trang, một flight")
    }
}
