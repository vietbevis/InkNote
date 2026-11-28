import AppKit
import XCTest
@testable import InkNoteCore

final class ImporterTests: XCTestCase {
    private func makeAssets() -> AssetStore { AssetStore(notebookFolder: tempDir("nb")) }

    private func write(_ data: Data, named name: String) throws -> URL {
        let url = tempDir("src").appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testTextFileBecomesAtLeastOnePage() async throws {
        let url = try write(Data("Xin chào thế giới\nDòng hai".utf8), named: "a.txt")
        let assets = makeAssets()
        let pages = try await DocumentImporter.makePages(from: url, assets: assets)
        XCTAssertGreaterThanOrEqual(pages.count, 1)
        guard case .pdf(let asset, let idx) = pages[0].background else { return XCTFail("nền phải là PDF") }
        XCTAssertEqual(idx, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: assets.url(for: asset).path))
        XCTAssertEqual(pages[0].size, PageSizePreset.a4Portrait.size)
    }

    func testLongTextFileBecomesSeveralPages() async throws {
        let text = (1...400).map { "Dòng số \($0): Lorem ipsum dolor sit amet, consectetur adipiscing elit." }.joined(separator: "\n")
        let url = try write(Data(text.utf8), named: "long.txt")
        let pages = try await DocumentImporter.makePages(from: url, assets: makeAssets())
        XCTAssertGreaterThan(pages.count, 3)
        for (i, p) in pages.enumerated() {
            guard case .pdf(_, let idx) = p.background else { return XCTFail() }
            XCTAssertEqual(idx, i)
        }
    }

    func testGeneratedThreePagePDFGivesThreePages() async throws {
        let url = try write(Fixtures.pdf(pages: 3), named: "three.pdf")
        let assets = makeAssets()
        let pages = try await DocumentImporter.makePages(from: url, assets: assets)
        XCTAssertEqual(pages.count, 3)
        XCTAssertEqual(pages[0].size, CGSize(width: 300, height: 400))
        // Tệp được sao chép vào assets.
        guard case .pdf(let asset, _) = pages[2].background else { return XCTFail() }
        XCTAssertTrue(FileManager.default.fileExists(atPath: assets.url(for: asset).path))
    }

    func testPNGGivesOneImagePage() async throws {
        let url = try write(Fixtures.png(width: 200, height: 100), named: "pic.png")
        let assets = makeAssets()
        let pages = try await DocumentImporter.makePages(from: url, assets: assets)
        XCTAssertEqual(pages.count, 1)
        guard case .image(let asset) = pages[0].background else { return XCTFail("nền phải là ảnh") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: assets.url(for: asset).path))
        XCTAssertEqual(pages[0].size, CGSize(width: 842, height: 421))   // ngang → rộng 842, giữ tỉ lệ
    }

    func testPortraitPNGUsesPortraitWidth() throws {
        let url = try write(Fixtures.png(width: 100, height: 200), named: "p.png")
        let pages = try DocumentImporter.makePagesSync(from: url, assets: makeAssets())
        XCTAssertEqual(pages[0].size, CGSize(width: 595, height: 1190))
    }

    func testRTFDocument() async throws {
        let attr = NSAttributedString(string: "Văn bản RTF\nDòng 2", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let data = try XCTUnwrap(attr.rtf(from: NSRange(location: 0, length: attr.length), documentAttributes: [:]))
        let url = try write(data, named: "doc.rtf")
        let pages = try await DocumentImporter.makePages(from: url, assets: makeAssets())
        XCTAssertGreaterThanOrEqual(pages.count, 1)
    }

    func testUnsupportedFileThrows() async throws {
        // .docx hỏng (không phải gói Office hợp lệ).
        let url = try write(Data((0..<512).map { UInt8(($0 * 37 + 11) % 256) }), named: "weird.docx")
        do {
            _ = try await DocumentImporter.makePages(from: url, assets: makeAssets())
            XCTFail("phải ném lỗi")
        } catch let e as ImportError {
            if case .unsupported = e {} else { XCTFail("kỳ vọng .unsupported, nhận \(e)") }
        }
    }

    func testEmptyTextFileThrowsEmpty() async throws {
        let url = try write(Data(), named: "empty.txt")
        do {
            _ = try await DocumentImporter.makePages(from: url, assets: makeAssets())
            XCTFail("phải ném lỗi")
        } catch let e as ImportError {
            if case .empty = e {} else { XCTFail("kỳ vọng .empty, nhận \(e)") }
        }
    }

    func testMissingFileThrows() async {
        let url = tempDir().appendingPathComponent("khong-co.pdf")
        do {
            _ = try await DocumentImporter.makePages(from: url, assets: makeAssets())
            XCTFail("phải ném lỗi")
        } catch {}
    }

    func testCorruptPDFThrowsUnreadable() async throws {
        let url = try write(Data("not a pdf".utf8), named: "bad.pdf")
        do {
            _ = try await DocumentImporter.makePages(from: url, assets: makeAssets())
            XCTFail("phải ném lỗi")
        } catch let e as ImportError {
            if case .unreadable = e {} else { XCTFail("kỳ vọng .unreadable, nhận \(e)") }
        }
    }

    func testErrorMessagesAreVietnamese() {
        XCTAssertEqual(ImportError.empty.errorDescription, "File không có nội dung.")
        XCTAssertEqual(ImportError.locked.errorDescription, "PDF đang bị khoá bằng mật khẩu.")
    }
}

final class ImporterRoutingTests: XCTestCase {
    func testOnlyKnownSafeTypesRunOffMainThread() {
        for ext in ["pdf", "png", "jpg", "jpeg", "heic", "docx", "doc", "odt", "rtf", "rtfd",
                    "txt", "md", "markdown", "csv", "json", "swift"] {
            XCTAssertFalse(DocumentImporter.requiresMainThread(URL(fileURLWithPath: "/x/a.\(ext)")), ext)
        }
        for ext in ["html", "htm", "shtml", "webarchive", "xhtml", "php", "weird", ""] {
            XCTAssertTrue(DocumentImporter.requiresMainThread(URL(fileURLWithPath: "/x/a.\(ext)")), ext)
        }
    }
}

final class ImporterClassifyTests: XCTestCase {
    func testClassifyMixedDrop() {
        let names = ["a.pdf", "b.PNG", "c.docx", "d.zip", "e.jpg", "f.md"]
        let u = names.map { URL(fileURLWithPath: "/tmp/x/\($0)") }
        let r = DocumentImporter.classifyDrop(u)
        XCTAssertEqual(r.documents, [u[0], u[2], u[5]])
        XCTAssertEqual(r.images, [u[1], u[4]])
        XCTAssertEqual(r.unsupported, [u[3]])
    }

    func testClassifyRemoteURLIsUnsupported() {
        let u = [URL(string: "https://example.com/a.pdf")!, URL(string: "https://example.com/b.png")!]
        let r = DocumentImporter.classifyDrop(u)
        XCTAssertEqual(r.unsupported, u)
        XCTAssertTrue(r.documents.isEmpty && r.images.isEmpty)
    }

    func testClassifyRTFDPackageDirectoryIsDocument() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/x.rtfd")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        let r = DocumentImporter.classifyDrop([dir])
        XCTAssertEqual(r.documents, [dir])
        XCTAssertTrue(r.unsupported.isEmpty)
    }

    func testClassifyDirectoryIsUnsupported() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let r = DocumentImporter.classifyDrop([dir])
        XCTAssertEqual(r.unsupported, [dir])
        XCTAssertTrue(r.documents.isEmpty && r.images.isEmpty)
    }
}
