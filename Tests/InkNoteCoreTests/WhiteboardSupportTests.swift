import AppKit
import XCTest
@testable import InkNoteCore

@MainActor
final class BoardExportTests: XCTestCase {
    private func board(_ strokes: [Stroke]) throws -> NotebookEditor {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let ed = try NotebookEditor(id: try lib.createWhiteboard(title: "b"), library: lib)
        for s in strokes { ed.addStroke(s, to: ed.notebook.pages[0].id) }
        return ed
    }

    func testBoardPDFExportUsesContentBounds() async throws {
        let a = Fixtures.line(from: -500, to: -400, y: -500), b = Fixtures.line(from: 300, to: 400, y: 200)
        let ed = try board([a, b])
        let url = tempDir().appendingPathComponent("b.pdf")
        try await ed.exportPDF(to: url)
        let doc = try XCTUnwrap(CGPDFDocument(url as CFURL))
        XCTAssertEqual(doc.numberOfPages, 1)
        let box = try XCTUnwrap(doc.page(at: 1)).getBoxRect(.mediaBox)
        let region = a.bounds.union(b.bounds).insetBy(dx: -PageRenderer.boardExportPadding, dy: -PageRenderer.boardExportPadding).integral
        XCTAssertEqual(box.width, region.width, accuracy: 0.5)
        XCTAssertEqual(box.height, region.height, accuracy: 0.5)
    }

    func testBoardPNGExportUsesContentBoundsAndIsCapped() throws {
        let a = Fixtures.line(from: -500, to: -400, y: -500), b = Fixtures.line(from: 300, to: 400, y: 200)
        let ed = try board([a, b])
        let data = try XCTUnwrap(ed.pagePNGData(at: 0, scale: 2))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        let region = a.bounds.union(b.bounds).insetBy(dx: -PageRenderer.boardExportPadding, dy: -PageRenderer.boardExportPadding).integral
        XCTAssertEqual(CGFloat(rep.pixelsWide), (region.width * 2).rounded(), accuracy: 1)
        XCTAssertEqual(CGFloat(rep.pixelsHigh), (region.height * 2).rounded(), accuracy: 1)

        let huge = try board([Fixtures.line(from: -50_000, to: 50_000, y: 0)])
        let big = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(huge.pagePNGData(at: 0, scale: 3))))
        XCTAssertLessThanOrEqual(max(big.pixelsWide, big.pixelsHigh), 16_384)
    }

    /// Hộp chữ rộng nhưng chữ ngắn, hộp chữ rỗng: vùng xuất bám theo glyph, không theo khung hộp.
    func testBoardExportRegionFitsTextGlyphsNotBoxFrame() {
        let tc = TextContent(string: "Hi", fontSize: 16, color: .ink)
        let frame = CGRect(x: 100, y: 100, width: 600, height: 400)
        let empty = PageElement(frame: CGRect(x: 2_000, y: 2_000, width: 300, height: 40),
                                content: .text(TextContent(string: "", fontSize: 16, color: .ink)))
        let page = Page(size: Page.whiteboardNominalSize, background: .paper(.blank), strokes: [],
                        elements: [PageElement(frame: frame, content: .text(tc)), empty])
        let ink = try! XCTUnwrap(TextMetrics.inkBounds(tc, in: frame))
        XCTAssertGreaterThan(ink.width, 5)
        XCTAssertLessThan(ink.width, 60)
        XCTAssertLessThan(ink.height, 30)
        XCTAssertTrue(frame.insetBy(dx: -1, dy: -1).contains(ink))
        let region = PageRenderer.boardExportRegion(page)
        let pad = PageRenderer.boardExportPadding
        XCTAssertEqual(region.minX, ink.minX - pad, accuracy: 1)
        XCTAssertEqual(region.minY, ink.minY - pad, accuracy: 1)
        XCTAssertEqual(region.width, ink.width + pad * 2, accuracy: 2)
        XCTAssertEqual(region.height, ink.height + pad * 2, accuracy: 2)
    }

    func testBoardExportRegionIncludesLegacyFillAndImages() {
        var filled = TextContent(string: "a", fontSize: 16, color: .ink)
        filled.fill = RGBA(1, 0, 0)
        let tf = CGRect(x: 0, y: 0, width: 200, height: 50)
        let img = PageElement(frame: CGRect(x: 500, y: 500, width: 100, height: 80), content: .image(asset: "x"))
        let page = Page(size: Page.whiteboardNominalSize, background: .paper(.blank), strokes: [],
                        elements: [PageElement(frame: tf, content: .text(filled)), img])
        let b = try! XCTUnwrap(PageRenderer.drawnBounds(of: page))
        XCTAssertTrue(b.contains(tf.insetBy(dx: -TextMetrics.fillOutset.width, dy: -TextMetrics.fillOutset.height)))
        XCTAssertTrue(b.contains(img.frame))
        XCTAssertNil(PageRenderer.drawnBounds(of: Page(size: Page.whiteboardNominalSize, background: .paper(.blank))))
    }
}

final class LibraryRootTests: XCTestCase {
    func testEnvironmentOverridesLibraryRoot() {
        let dir = "/tmp/inknote-sample-lib"
        XCTAssertEqual(LibraryStore.defaultRoot(environment: ["INKNOTE_LIBRARY_ROOT": dir]).path, dir)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(LibraryStore.defaultRoot(environment: ["INKNOTE_LIBRARY_ROOT": "~/x"]).path, home + "/x")
        let normal = LibraryStore.defaultRoot(environment: [:]).path
        XCTAssertTrue(normal.hasSuffix("Application Support/InkNote/Notebooks"), normal)
        XCTAssertEqual(LibraryStore.defaultRoot(environment: ["INKNOTE_LIBRARY_ROOT": "  "]).path, normal)
    }

    func testRelativeRootResolvesAgainstCurrentDirectory() {
        let r = LibraryStore.defaultRoot(environment: ["INKNOTE_LIBRARY_ROOT": "lib/sub"], currentDirectory: "/tmp")
        XCTAssertEqual(r.path, "/tmp/lib/sub")
    }

    func testUnusableRootFallsBackToDefault() throws {
        let normal = LibraryStore.defaultRoot(environment: [:]).path
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("inknote-notadir-\(UUID().uuidString)")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        // Một tệp thường, và một đường dẫn nằm dưới tệp đó: đều không dùng được.
        XCTAssertEqual(LibraryStore.defaultRoot(environment: ["INKNOTE_LIBRARY_ROOT": file.path]).path, normal)
        XCTAssertEqual(LibraryStore.defaultRoot(environment: ["INKNOTE_LIBRARY_ROOT": file.path + "/sub"]).path, normal)
        // Thư mục chưa tồn tại nhưng tạo được: giữ nguyên.
        let ok = FileManager.default.temporaryDirectory.appendingPathComponent("inknote-new-\(UUID().uuidString)/a").path
        XCTAssertEqual(LibraryStore.defaultRoot(environment: ["INKNOTE_LIBRARY_ROOT": ok]).path, ok)
    }
}

@MainActor
final class SampleLibraryTests: XCTestCase {
    func testGeneratesThreeNotebooksThatLoad() throws {
        let root = tempDir("samples")
        let t0 = CFAbsoluteTimeGetCurrent()
        let ids = try SampleLibrary.generate(at: root)
        print("PERF sample library generated in \(String(format: "%.2f", CFAbsoluteTimeGetCurrent() - t0)) s")
        XCTAssertEqual(ids.count, 3)
        let lib = LibraryStore(root: root, moveToTrash: false)
        XCTAssertEqual(lib.notebooks.count, 3)
        var kinds: [NotebookKind] = []
        for m in lib.notebooks {
            let t1 = CFAbsoluteTimeGetCurrent()
            let nb = try lib.load(m.id)
            let dt = CFAbsoluteTimeGetCurrent() - t1
            kinds.append(nb.kind)
            XCTAssertTrue(FileManager.default.fileExists(atPath: lib.thumbnailURL(for: m.id).path))
            if nb.isWhiteboard {
                print("PERF decode 50k-stroke board: \(String(format: "%.3f", dt)) s")
                XCTAssertEqual(nb.pages.count, 1)
                let page = nb.pages[0]
                XCTAssertGreaterThanOrEqual(page.strokes.count, 50_000)
                let b = try XCTUnwrap(PageRenderer.contentBounds(of: page))
                XCTAssertGreaterThan(b.width, 18_000)
                XCTAssertGreaterThan(b.height, 18_000)
                XCTAssertTrue(page.elements.contains { if case .text = $0.content { return true }; return false })
                let images = page.elements.compactMap { el -> String? in
                    if case .image(let a) = el.content { return a }; return nil
                }
                XCTAssertFalse(images.isEmpty)
                let assets = AssetStore(notebookFolder: lib.folder(for: m.id))
                for a in images { XCTAssertNotNil(assets.imagePixelSize(a)) }
                let t2 = CFAbsoluteTimeGetCurrent()
                _ = try JSONDecoder().decode(Notebook.self, from: JSONEncoder().encode(nb))
                let rt = CFAbsoluteTimeGetCurrent() - t2
                print("PERF encode+decode 50k-stroke board: \(String(format: "%.3f", rt)) s")
                XCTAssertLessThan(rt, 1.5)
            } else if nb.pages.count >= 250 {
                guard case .pdf = nb.pages[0].background else { return XCTFail("pdf background expected") }
                XCTAssertFalse(nb.pages[0].strokes.isEmpty)
            } else {
                XCTAssertEqual(nb.pages.count, 5)
                XCTAssertTrue(nb.pages.allSatisfy { !$0.strokes.isEmpty })
                XCTAssertEqual(nb.pages[0].background, .paper(.lined))
            }
        }
        XCTAssertEqual(kinds.filter { $0 == .whiteboard }.count, 1)
        let pdfNotebook = lib.notebooks.first { $0.pageCount >= 250 }
        XCTAssertNotNil(pdfNotebook, "one notebook imported from a ~300-page PDF")
        print("PERF sample PDF pages: \(pdfNotebook?.pageCount ?? 0)")
    }
}

@MainActor
final class BoardViewSupportTests: XCTestCase {
    private func board() throws -> NotebookEditor {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        return try NotebookEditor(id: try lib.createWhiteboard(title: "b"), library: lib)
    }

    func testBoardImageWithoutPointGoesToViewportCenter() throws {
        let ed = try board()
        let pid = ed.notebook.pages[0].id
        ed.viewportCenter = CGPoint(x: 5000, y: -3000)
        ed.addImageElement(named: "x.png", size: CGSize(width: 100, height: 50), to: pid, at: nil)
        let f = try XCTUnwrap(ed.notebook.pages[0].elements.last).frame
        XCTAssertEqual(f.midX, 5000, accuracy: 0.01)
        XCTAssertEqual(f.midY, -3000, accuracy: 0.01)
    }

    func testBoardPastedTextWithoutPointGoesToViewportCenter() throws {
        let ed = try board()
        let pid = ed.notebook.pages[0].id
        ed.viewportCenter = CGPoint(x: -800, y: 1200)
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        defer { pb.clearContents(); if let saved { pb.setString(saved, forType: .string) } }
        pb.clearContents()
        pb.setString("xin chào", forType: .string)
        XCTAssertTrue(ed.pasteFromClipboard(onto: pid))
        let f = try XCTUnwrap(ed.notebook.pages[0].elements.last).frame
        XCTAssertEqual(f.midX, -800, accuracy: 0.01)
        XCTAssertEqual(f.midY, 1200, accuracy: 0.01)
    }

    func testSpatialIndexMatchesStrokeIndices() throws {
        let ed = try board()
        let pid = ed.notebook.pages[0].id
        for i in 0..<50 { ed.addStroke(Fixtures.line(from: CGFloat(i * 40), to: CGFloat(i * 40 + 30), y: CGFloat(i * 10)), to: pid) }
        let grid = ed.spatialIndex(on: pid)
        XCTAssertEqual(grid.count, 50)
        let r = CGRect(x: 100, y: 0, width: 300, height: 200)
        XCTAssertEqual(grid.query(r), ed.strokeIndices(on: pid, in: r))
    }

    func testBoardPatternSpacingStaysReadable() {
        XCTAssertEqual(BoardPattern.spacing(base: 18, zoom: 1), 18, accuracy: 0.001)
        XCTAssertEqual(BoardPattern.spacing(base: 18, zoom: 2), 36, accuracy: 0.001)
        for z in stride(from: 0.05, through: 8, by: 0.01) {
            let s = BoardPattern.spacing(base: 18, zoom: CGFloat(z))
            XCTAssertGreaterThanOrEqual(s, 8)
            XCTAssertLessThan(s, 18 * max(1, CGFloat(z)) * 2 + 0.001)
        }
    }

    func testBoardPatternDrawIsBoundedAndFast() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 3840, height: 2160, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.scaleBy(x: 2, y: 2)
        let view = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        var worst = 0.0
        for z in [0.05, 0.11, 0.23, 0.45, 1.0, 3.0] as [CGFloat] {
            let cam = Camera(offset: CGPoint(x: -1234.5, y: 987.25), zoom: z)
            let t0 = CFAbsoluteTimeGetCurrent()
            let n = BoardPattern.draw(.dotted, color: .white, camera: cam, viewRect: view, in: ctx)
            worst = max(worst, CFAbsoluteTimeGetCurrent() - t0); print("PERF z=\(z) n=\(n) \((CFAbsoluteTimeGetCurrent() - t0) * 1000) ms")
            XCTAssertLessThanOrEqual(n, (1920 / 8 + 2) * (1080 / 8 + 2))
            XCTAssertGreaterThan(n, 0)
        }
        XCTAssertEqual(BoardPattern.draw(.blank, color: .white, camera: Camera(), viewRect: view, in: ctx), 0)
        print("PERF board pattern worst draw \(String(format: "%.1f", worst * 1000)) ms")
        XCTAssertLessThan(worst, 0.05)
    }

    func testBoardPatternDotsLandOnWorldGrid() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // offset (-0, -0), zoom 1: chấm tại bội số 18 pt.
        BoardPattern.draw(.dotted, color: .white, camera: Camera(), viewRect: CGRect(x: 0, y: 0, width: 100, height: 100), in: ctx)
        let px = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        func red(_ x: Int, _ y: Int) -> UInt8 { px[(99 - y) * 400 + x * 4] }
        let dot = [red(35, 35), red(36, 35), red(35, 36), red(36, 36)]
        print("dot neighbourhood", dot)
        XCTAssertLessThan(dot.min() ?? 255, 235, "chấm tại (36,36)")
        XCTAssertEqual(red(38, 36), 255)
        XCTAssertEqual(red(36, 38), 255)
        XCTAssertEqual(red(27, 27), 255, "giấy giữa hai chấm")
    }

    /// Vẽ riêng một vùng con (như lớp vector đè) phải cho đúng từng pixel như khi vẽ cả khung — không lệch 1 px.
    func testBoardPatternSubRectMatchesFullDrawPixelForPixel() throws {
        func render(_ rect: CGRect, zoom: CGFloat) throws -> [UInt8] {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 1600,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 240))
            ctx.scaleBy(x: 2, y: 2)
            let cam = Camera(offset: CGPoint(x: 13.3, y: 7.7), zoom: zoom)
            BoardPattern.draw(.dotted, color: .white, camera: cam, viewRect: rect, in: ctx)
            let data = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            return Array(UnsafeBufferPointer(start: data, count: 1600 * 240))
        }
        for z in [1.0, 1.37, 2.3] as [CGFloat] {
            let sub = CGRect(x: 37.5, y: 20, width: 80, height: 50)
            let full = try render(CGRect(x: 0, y: 0, width: 200, height: 120), zoom: z)
            let part = try render(sub, zoom: z)
            var diff = 0
            for py in Int(20 * 2)..<Int(70 * 2) {
                for pxl in Int(37.5 * 2)..<Int(117.5 * 2) {
                    // bộ nhớ: hàng 0 = đỉnh ảnh (y lớn nhất trong CG)
                    let row = 240 - 1 - py
                    if full[row * 1600 + pxl * 4] != part[row * 1600 + pxl * 4] { diff += 1 }
                }
            }
            XCTAssertEqual(diff, 0, "zoom \(z): \(diff) pixel lệch giữa vẽ cả khung và vẽ vùng con")
        }
    }
}
