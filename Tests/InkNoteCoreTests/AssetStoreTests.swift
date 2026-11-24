import AppKit
import XCTest
@testable import InkNoteCore

final class AssetStoreTests: XCTestCase {
    private func makeAssets() -> AssetStore { AssetStore(notebookFolder: tempDir("nb")) }

    func testDownsampledImageIsNoLargerThanMaxPixel() throws {
        let assets = makeAssets()
        let name = try assets.add(data: Fixtures.png(width: 1000, height: 500), ext: "png")
        let img = try XCTUnwrap(assets.image(name, maxPixel: 128))
        XCTAssertLessThanOrEqual(max(img.width, img.height), 128)
        XCTAssertEqual(max(img.width, img.height), 128)
        XCTAssertEqual(Double(img.width) / Double(img.height), 2, accuracy: 0.05)
        // Không phóng to quá ảnh gốc.
        let big = try XCTUnwrap(assets.image(name, maxPixel: 4096))
        XCTAssertEqual(max(big.width, big.height), 1000)
    }

    func testCacheHitReturnsSameObject() throws {
        let assets = makeAssets()
        let name = try assets.add(data: Fixtures.png(width: 400, height: 300), ext: "png")
        let a = try XCTUnwrap(assets.image(name, maxPixel: 256))
        let b = try XCTUnwrap(assets.image(name, maxPixel: 256))
        XCTAssertTrue(a === b)
        // Cùng bucket luỹ thừa 2 (129…256) dùng chung ảnh.
        let c = try XCTUnwrap(assets.image(name, maxPixel: 200))
        XCTAssertTrue(a === c)
        // Bucket khác → ảnh khác.
        let d = try XCTUnwrap(assets.image(name, maxPixel: 64))
        XCTAssertFalse(a === d)
    }

    func testPixelSizeWithoutDecoding() throws {
        let assets = makeAssets()
        let name = try assets.add(data: Fixtures.png(width: 321, height: 123), ext: "png")
        XCTAssertEqual(assets.imagePixelSize(name), CGSize(width: 321, height: 123))
        XCTAssertNil(assets.imagePixelSize("khong-co.png"))
    }

    func testMissingImageReturnsNil() {
        XCTAssertNil(makeAssets().image("khong-co.png", maxPixel: 100))
    }

    func testBuckets() {
        XCTAssertEqual(AssetStore.bucket(for: 1), 64)
        XCTAssertEqual(AssetStore.bucket(for: 64), 64)
        XCTAssertEqual(AssetStore.bucket(for: 65), 128)
        XCTAssertEqual(AssetStore.bucket(for: 1000), 1024)
    }

    func testWithPDFReturnsNilForMissingFile() {
        XCTAssertNil(makeAssets().withPDF("none.pdf") { $0.numberOfPages })
    }

    func testWithPDFBasics() throws {
        let assets = makeAssets()
        let name = try assets.add(data: Fixtures.pdf(pages: 4), ext: "pdf")
        XCTAssertEqual(assets.withPDF(name) { $0.numberOfPages }, 4)
    }

    func testConcurrentWithPDFFromEightThreads() throws {
        let assets = makeAssets()
        let name = try assets.add(data: Fixtures.pdf(pages: 5), ext: "pdf")
        let ok = NSLock()
        var successes = 0
        DispatchQueue.concurrentPerform(iterations: 8) { t in
            for k in 0..<10 {
                let img: CGImage? = assets.withPDF(name) { doc in
                    guard let page = doc.page(at: (t + k) % 5 + 1) else { return nil }
                    return PDFUtil.bitmap(page, size: CGSize(width: 300, height: 400), scale: 1)
                } ?? nil
                if img != nil { ok.lock(); successes += 1; ok.unlock() }
            }
        }
        XCTAssertEqual(successes, 80)
    }

    func testConcurrentImageDecodes() throws {
        let assets = makeAssets()
        let name = try assets.add(data: Fixtures.png(width: 600, height: 600), ext: "png")
        DispatchQueue.concurrentPerform(iterations: 8) { t in
            for k in 0..<5 {
                XCTAssertNotNil(assets.image(name, maxPixel: CGFloat(64 << ((t + k) % 4))))
            }
        }
    }

    func testRendererDrawsImageElementsAndBackgrounds() throws {
        let assets = makeAssets()
        let name = try assets.add(data: Fixtures.png(width: 2000, height: 1000), ext: "png")
        var page = Page(size: CGSize(width: 200, height: 100), background: .image(asset: name))
        page.elements = [PageElement(frame: CGRect(x: 10, y: 10, width: 50, height: 25), content: .image(asset: name))]
        let img = try XCTUnwrap(PageRenderer.renderImage(page, assets: assets, scale: 1))
        XCTAssertEqual(img.width, 200)
        XCTAssertEqual(img.height, 100)
        // Ảnh gốc hiện đã được thu nhỏ trong cache: lần đầu bucket cho 200px → ≤256.
        let cached = try XCTUnwrap(assets.image(name, maxPixel: 200))
        XCTAssertLessThanOrEqual(max(cached.width, cached.height), 256)
    }
}

final class AssetStoreAsyncImageTests: XCTestCase {
    func testCachedImageMissThenAsyncDecodeThenHit() async throws {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Fixtures.png(width: 400, height: 300), ext: "png")
        XCTAssertNil(assets.cachedImage(name, maxPixel: 256))
        await withCheckedContinuation { c in assets.decodeImageAsync(name, maxPixel: 256) { c.resume() } }
        XCTAssertEqual(assets.cachedImage(name, maxPixel: 256)?.exact, true)
        XCTAssertNotNil(assets.cachedImage(name, maxPixel: 1024), "rơi về bucket khác khi chưa có bucket đúng")
        XCTAssertEqual(assets.cachedImage(name, maxPixel: 1024)?.exact, false)
    }
}
