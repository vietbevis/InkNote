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

/// Nhóm `CGPDFDocument` của một tệp: mở thêm khi tranh chấp, nhưng các bản thừa đang rảnh phải được thả
/// (đóng sổ, áp lực bộ nhớ, rảnh một lúc) — chỉ giữ lại tối đa một bản.
final class AssetStorePDFPoolTests: XCTestCase {
    /// `n` luồng cùng giữ một bản tới khi `release` được gọi; trả về sau khi cả `n` đã mượn được.
    private final class Holders: @unchecked Sendable {
        let entered = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        let done = DispatchGroup()
        var n = 0
        func hold(_ assets: AssetStore, _ name: String, count: Int) {
            n += count
            for _ in 0..<count {
                done.enter()
                Thread.detachNewThread { [self] in
                    _ = assets.withPDF(name) { _ in self.entered.signal(); self.gate.wait() }
                    self.done.leave()
                }
            }
            for _ in 0..<count { entered.wait() }
        }
        func release(_ count: Int) { for _ in 0..<count { gate.signal() } }
        func releaseAllAndWait() { release(n); done.wait(); n = 0 }
    }

    private func pdfStore(idleTrimDelay: TimeInterval = 3600) throws -> (AssetStore, String) {
        let assets = AssetStore(notebookFolder: tempDir("nb"), pdfIdleTrimDelay: idleTrimDelay)
        return (assets, try assets.add(data: Fixtures.pdf(pages: 3), ext: "pdf"))
    }

    func testTrimDropsIdleExtrasButKeepsOne() throws {
        let (assets, name) = try pdfStore()
        let h = Holders()
        h.hold(assets, name, count: 3)
        XCTAssertEqual(assets.openPDFCount(name), 3)
        h.releaseAllAndWait()
        XCTAssertEqual(assets.openPDFCount(name), 3, "chưa trim: các bản rảnh vẫn mở")
        assets.trimPDFs()
        XCTAssertEqual(assets.openPDFCount(name), 1)
        XCTAssertEqual(assets.withPDF(name) { $0.numberOfPages }, 3, "bản còn lại vẫn dùng được")
    }

    func testTrimNeverClosesCheckedOutDocuments() throws {
        let (assets, name) = try pdfStore()
        let h = Holders()
        h.hold(assets, name, count: 2)
        assets.trimPDFs()
        XCTAssertEqual(assets.openPDFCount(name), 2, "hai bản đang được mượn: không đóng bản nào")
        h.releaseAllAndWait()
        XCTAssertEqual(assets.openPDFCount(name), 2)
        assets.trimPDFs()
        XCTAssertEqual(assets.openPDFCount(name), 1)
    }

    func testIdlePoolTrimsItselfAfterDelay() throws {
        let (assets, name) = try pdfStore(idleTrimDelay: 0.1)
        let h = Holders()
        h.hold(assets, name, count: 3)
        h.releaseAllAndWait()
        let deadline = Date().addingTimeInterval(3)
        while assets.openPDFCount(name) > 1 && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(assets.openPDFCount(name), 1)
    }

    func testIdleTrimWaitsWhileThePoolIsBusy() throws {
        let (assets, name) = try pdfStore(idleTrimDelay: 0.3)
        let h = Holders()
        h.hold(assets, name, count: 2)
        h.release(1)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(assets.openPDFCount(name), 2, "còn bản đang mượn: nhóm chưa rảnh, không thả")
        h.releaseAllAndWait()
    }

    func testMemoryPressureTrimsEveryStore() throws {
        let (a, na) = try pdfStore()
        let (b, nb) = try pdfStore()
        let h = Holders()
        h.hold(a, na, count: 2)
        h.hold(b, nb, count: 3)
        h.releaseAllAndWait()
        AssetStore.trimAllPDFs()
        XCTAssertEqual(a.openPDFCount(na), 1)
        XCTAssertEqual(b.openPDFCount(nb), 1)
    }

    /// Bản trả về được giao cho luồng render trang đang thấy trước, dù luồng xuất/nhập đã chờ trước đó.
    func testUrgentCheckoutIsServedBeforeEarlierNormalWaiter() throws {
        let assets = AssetStore(notebookFolder: tempDir("nb"), pdfInstancesPerFile: 1)
        let name = try assets.add(data: Fixtures.pdf(pages: 1), ext: "pdf")
        let h = Holders()
        h.hold(assets, name, count: 1)
        let order = NSLock(); var served: [String] = []
        let done = DispatchGroup()
        for (label, urgent, delay) in [("normal", false, 0.0), ("urgent", true, 0.1)] {
            done.enter()
            Thread.detachNewThread {
                Thread.sleep(forTimeInterval: delay)
                _ = assets.withPDF(name, urgent: urgent) { _ in order.lock(); served.append(label); order.unlock() }
                done.leave()
            }
        }
        Thread.sleep(forTimeInterval: 0.3)
        h.releaseAllAndWait()
        done.wait()
        XCTAssertEqual(served, ["urgent", "normal"])
    }
}

@MainActor
final class EditorClosePDFPoolTests: XCTestCase {
    func testClosingTheNotebookReleasesExtraPDFCopies() throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        let editor = try NotebookEditor(id: id, library: lib)
        let name = try editor.assets.add(data: Fixtures.pdf(pages: 2), ext: "pdf")
        let assets = editor.assets
        let entered = DispatchSemaphore(value: 0), gate = DispatchSemaphore(value: 0), done = DispatchGroup()
        for _ in 0..<2 {
            done.enter()
            Thread.detachNewThread { _ = assets.withPDF(name) { _ in entered.signal(); gate.wait() }; done.leave() }
        }
        entered.wait(); entered.wait()
        gate.signal(); gate.signal(); done.wait()
        XCTAssertEqual(assets.openPDFCount(name), 2)
        editor.close()
        XCTAssertEqual(assets.openPDFCount(name), 1)
    }
}
