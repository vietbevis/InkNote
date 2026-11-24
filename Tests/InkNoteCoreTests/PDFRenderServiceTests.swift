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
                cont.resume(returning: (img, s))
            }
        }
    }

    func testBucketChoosesSmallestPowerOfTwoAboveDensity() {
        XCTAssertEqual(PDFRenderService.bucket(forDensity: 1.3, pageSize: CGSize(width: 595, height: 842), maxPixels: 16_000_000), 2)
        XCTAssertEqual(PDFRenderService.bucket(forDensity: 20, pageSize: CGSize(width: 595, height: 842), maxPixels: 16_000_000), 4)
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

    func testShouldRerenderHysteresis() {
        XCTAssertFalse(PDFRenderService.shouldRerender(displayed: 2, needed: 2.4))
        XCTAssertTrue(PDFRenderService.shouldRerender(displayed: 2, needed: 2.6))
        XCTAssertTrue(PDFRenderService.shouldRerender(displayed: 2, needed: 0.9))
        XCTAssertFalse(PDFRenderService.shouldRerender(displayed: 2, needed: 1.1))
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
