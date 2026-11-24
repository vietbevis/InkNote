import XCTest
@testable import InkNoteCore

@MainActor
final class ImportFailureTests: XCTestCase {
    private func lockedPDF(in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent("locked.pdf")
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let aux = [kCGPDFContextUserPassword as String: "x", kCGPDFContextOwnerPassword as String: "y"] as CFDictionary
        let ctx = CGContext(url as CFURL, mediaBox: &box, aux)!
        ctx.beginPDFPage(nil); ctx.fill(CGRect(x: 10, y: 10, width: 50, height: 50)); ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    private func entries(_ url: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    func testLockedPDFImportLeavesNoOrphans() async throws {
        let src = tempDir("src")
        let pdf = try lockedPDF(in: src)
        let root = tempDir("lib")
        let lib = LibraryStore(root: root, moveToTrash: false)
        let before = entries(root)
        do {
            _ = try await lib.createNotebook(fromDocument: pdf)
            XCTFail("phải ném lỗi")
        } catch ImportError.locked {
        } catch { XCTFail("sai lỗi: \(error)") }
        XCTAssertEqual(entries(root), before)
    }

    func testLockedPDFIntoOpenNotebookLeavesNoOrphanAsset() async throws {
        let src = tempDir("src")
        let pdf = try lockedPDF(in: src)
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        let assetsDir = ed.assets.folder
        let before = entries(assetsDir)
        await ed.insertDocuments([pdf], after: 0)
        XCTAssertEqual(entries(assetsDir), before)
        XCTAssertEqual(ed.notebook.pages.count, 1)
        XCTAssertNotNil(ed.errorMessage)
    }

    func testCorruptDocxLeavesNoOrphanAsset() async throws {
        let src = tempDir("src")
        let docx = src.appendingPathComponent("bad.docx")
        try Data((0..<2000).map { _ in UInt8.random(in: 0...255) }).write(to: docx)
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        let before = entries(ed.assets.folder)
        do {
            _ = try await DocumentImporter.makePages(from: docx, assets: ed.assets)
            XCTFail("phải ném lỗi")
        } catch {}
        XCTAssertEqual(entries(ed.assets.folder), before)
        await ed.insertDocuments([docx], after: 0)
        XCTAssertEqual(entries(ed.assets.folder), before)
        XCTAssertEqual(ed.notebook.pages.count, 1)
    }

    func testExportDrawsImagesAtFullResolution() throws {
        let dir = tempDir()
        let assets = AssetStore(notebookFolder: dir)
        // Ảnh nhiễu 1200x1200 hiển thị trong khung 100 pt: bản thu nhỏ chỉ ~512 px.
        let n = 1200
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        var rng = SeededRNG(seed: 1)
        for i in 0..<bytes.count { bytes[i] = i % 4 == 3 ? 255 : UInt8.random(in: 0...255, using: &rng) }
        let cg = CGContext(data: &bytes, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
        let name = try assets.add(data: png, ext: "png")
        var page = Page(size: CGSize(width: 300, height: 300), background: .paper(.blank))
        page.elements.append(PageElement(frame: CGRect(x: 10, y: 10, width: 100, height: 100), content: .image(asset: name)))
        let out = dir.appendingPathComponent("o.pdf")
        try PageRenderer.exportPDF(pages: [page], assets: assets, to: out)
        let size = (try FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
        XCTAssertGreaterThan(size, 3_000_000, "ảnh nhúng phải ở độ phân giải gốc (~4.3 MB thô)")
        XCTAssertEqual(assets.image(name, maxPixel: nil)?.width, n)
    }
}
