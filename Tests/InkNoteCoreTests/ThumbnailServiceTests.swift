import XCTest
@testable import InkNoteCore

final class ThumbnailServiceTests: XCTestCase {
    private func page() -> Page { Page(size: CGSize(width: 595, height: 842), background: .paper(.lined)) }

    func testThumbnailWidthMatches() async throws {
        let assets = AssetStore(notebookFolder: tempDir())
        let svc = ThumbnailService()
        let img = await svc.thumbnail(for: page(), revision: 0, assets: assets, width: 128)
        XCTAssertEqual(img?.width, 256)
        XCTAssertEqual(img?.height, Int((256.0 * 842 / 595).rounded()))
    }

    func testSameRevisionIsCached() async throws {
        let assets = AssetStore(notebookFolder: tempDir())
        let svc = ThumbnailService()
        let p = page()
        let a = await svc.thumbnail(for: p, revision: 3, assets: assets, width: 128)
        let b = await svc.thumbnail(for: p, revision: 3, assets: assets, width: 128)
        XCTAssertNotNil(a)
        XCTAssertTrue(a === b)
        XCTAssertEqual(svc.renderCount, 1)
    }

    func testNewRevisionRerenders() async throws {
        let assets = AssetStore(notebookFolder: tempDir())
        let svc = ThumbnailService()
        var p = page()
        let a = await svc.thumbnail(for: p, revision: 1, assets: assets, width: 128)
        p.strokes.append(Fixtures.line(from: 10, to: 300, y: 100))
        let b = await svc.thumbnail(for: p, revision: 2, assets: assets, width: 128)
        XCTAssertFalse(a === b)
        XCTAssertEqual(svc.renderCount, 2)
    }

    func testConcurrentRequestsRenderOnce() async throws {
        let assets = AssetStore(notebookFolder: tempDir())
        let svc = ThumbnailService()
        let p = page()
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<6 { g.addTask { _ = await svc.thumbnail(for: p, revision: 0, assets: assets, width: 128) } }
        }
        XCTAssertEqual(svc.renderCount, 1)
    }

    func testPDFBackgroundThumbnailRendersWithoutBlockingAndHasContent() async throws {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Fixtures.pdf(pages: 2, size: CGSize(width: 300, height: 400)), ext: "pdf")
        let p = Page(size: CGSize(width: 300, height: 400), background: .pdf(asset: name, index: 1))
        let svc = ThumbnailService(pdf: PDFRenderService())
        let img = await svc.thumbnail(for: p, revision: 0, assets: assets, width: 100)
        XCTAssertEqual(img?.width, 200)
    }
}

final class ThumbnailNeverHangsTests: XCTestCase {
    func testUnreadablePDFThumbnailCompletes() async throws {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Data("hỏng".utf8), ext: "pdf")
        let p = Page(size: CGSize(width: 300, height: 400), background: .pdf(asset: name, index: 0))
        let svc = ThumbnailService(pdf: PDFRenderService())
        let img = await svc.thumbnail(for: p, revision: 0, assets: assets, width: 100)
        XCTAssertNotNil(img, "vẫn trả thumbnail (nền trắng) thay vì treo")
    }
}

/// Thanh bên cuộn qua: SwiftUI huỷ `.task` của ô → yêu cầu PDF `.thumbnail` đang chờ phải được bỏ, không render nữa.
final class ThumbnailCancellationTests: XCTestCase {
    func testCancelledThumbnailDropsItsQueuedPDFRender() async throws {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Fixtures.pdf(pages: 1, size: CGSize(width: 300, height: 400)), ext: "pdf")
        let p = Page(size: CGSize(width: 300, height: 400), background: .pdf(asset: name, index: 0))
        let pdf = PDFRenderService(concurrency: 1)
        pdf.isSuspended = true
        let svc = ThumbnailService(pdf: pdf)
        let task = Task { await svc.thumbnail(for: p, revision: 0, assets: assets, width: 100) }
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        try await Task.sleep(nanoseconds: 100_000_000)
        pdf.isSuspended = false
        let img = await task.value
        pdf.waitUntilIdle()
        XCTAssertNil(img, "đã huỷ: không trả thumbnail")
        XCTAssertEqual(pdf.renderCount, 0, "việc render PDF đang chờ đã bị bỏ")
        // Không cache thumbnail trắng của lần bị huỷ: lần sau render thật.
        let again = await svc.thumbnail(for: p, revision: 0, assets: assets, width: 100)
        XCTAssertEqual(again?.width, 200)
        XCTAssertEqual(pdf.renderCount, 1)
    }

    func testCancellingOneOfTwoWaitersKeepsTheRender() async throws {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        let name = try assets.add(data: Fixtures.pdf(pages: 1, size: CGSize(width: 300, height: 400)), ext: "pdf")
        let p = Page(size: CGSize(width: 300, height: 400), background: .pdf(asset: name, index: 0))
        let pdf = PDFRenderService(concurrency: 1)
        pdf.isSuspended = true
        let svc = ThumbnailService(pdf: pdf)
        let a = Task { await svc.thumbnail(for: p, revision: 0, assets: assets, width: 100) }
        let b = Task { await svc.thumbnail(for: p, revision: 0, assets: assets, width: 100) }
        try await Task.sleep(nanoseconds: 100_000_000)
        a.cancel()
        try await Task.sleep(nanoseconds: 50_000_000)
        pdf.isSuspended = false
        let kept = await b.value
        XCTAssertEqual(kept?.width, 200)
        XCTAssertEqual(pdf.renderCount, 1)
    }
}
