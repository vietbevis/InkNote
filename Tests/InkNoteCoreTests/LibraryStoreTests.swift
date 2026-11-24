import XCTest
@testable import InkNoteCore

@MainActor
final class LibraryStoreTests: XCTestCase {
    private func makeStore() -> LibraryStore {
        LibraryStore(root: tempDir("lib"), moveToTrash: false)
    }

    func testInjectedRootIsUsedAndEmpty() {
        let root = tempDir("lib")
        let store = LibraryStore(root: root, moveToTrash: false)
        XCTAssertEqual(store.root, root)
        XCTAssertTrue(store.notebooks.isEmpty)
    }

    func testCreateNotebook() throws {
        let store = makeStore()
        let id = try store.createNotebook(title: "  Toán  ", style: .grid, size: .a5Portrait, paperColor: .cream)
        XCTAssertEqual(store.notebooks.count, 1)
        let meta = try XCTUnwrap(store.notebooks.first)
        XCTAssertEqual(meta.id, id)
        XCTAssertEqual(meta.title, "Toán")
        XCTAssertEqual(meta.pageCount, 1)
        XCTAssertEqual(meta.kind, .notebook)
        let nb = try store.load(id)
        XCTAssertEqual(nb.pages[0].size, PageSizePreset.a5Portrait.size)
        XCTAssertEqual(nb.pages[0].background, .paper(.grid))
        XCTAssertEqual(nb.pages[0].paperColor, .cream)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.thumbnailURL(for: id).path))
    }

    func testEmptyTitleGetsDefault() throws {
        let store = makeStore()
        let id = try store.createNotebook(title: "   ", style: .blank, size: .a4Portrait, paperColor: .white)
        XCTAssertEqual(try store.load(id).title, "Sổ tay mới")
    }

    func testCreateWhiteboard() throws {
        let store = makeStore()
        let id = try store.createWhiteboard(title: "Ý tưởng")
        let nb = try store.load(id)
        XCTAssertEqual(nb.kind, .whiteboard)
        XCTAssertTrue(nb.isWhiteboard)
        XCTAssertEqual(nb.pages.count, 1)
        XCTAssertEqual(nb.pages[0].background, .paper(.dotted))
        XCTAssertEqual(nb.pages[0].size, Page.whiteboardNominalSize)
        XCTAssertEqual(store.notebooks.first?.kind, .whiteboard)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.thumbnailURL(for: id).path))
        let id2 = try store.createWhiteboard(title: "", style: .grid, paperColor: .cream)
        XCTAssertEqual(try store.load(id2).pages[0].background, .paper(.grid))
    }

    func testRename() async throws {
        let store = makeStore()
        let id = try store.createNotebook(title: "A", style: .lined, size: .a4Portrait, paperColor: .white)
        await store.rename(id, to: "  B  ")
        XCTAssertEqual(store.notebooks.first?.title, "B")
        XCTAssertEqual(try store.load(id).title, "B")
        await store.rename(id, to: "   ")   // rỗng → bỏ qua
        XCTAssertEqual(store.notebooks.first?.title, "B")
    }

    func testDuplicate() async throws {
        let store = makeStore()
        let id = try store.createWhiteboard(title: "Gốc")
        await store.duplicate(id)
        XCTAssertEqual(store.notebooks.count, 2)
        let copy = try XCTUnwrap(store.notebooks.first { $0.id != id })
        XCTAssertEqual(copy.title, "Gốc (bản sao)")
        XCTAssertEqual(copy.kind, .whiteboard)
        let nb = try store.load(copy.id)
        XCTAssertEqual(nb.id, copy.id)
        XCTAssertEqual(try store.load(id).title, "Gốc")
    }

    func testDelete() throws {
        let store = makeStore()
        let id = try store.createNotebook(title: "X", style: .lined, size: .a4Portrait, paperColor: .white)
        let other = try store.createNotebook(title: "Y", style: .lined, size: .a4Portrait, paperColor: .white)
        store.delete(id)
        XCTAssertEqual(store.notebooks.map(\.id), [other])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder(for: id).path))
    }

    func testReloadPicksUpNotebookWithoutMetaFile() throws {
        let store = makeStore()
        let id = try store.createNotebook(title: "Z", style: .lined, size: .a4Portrait, paperColor: .white)
        try FileManager.default.removeItem(at: store.folder(for: id).appendingPathComponent("meta.json"))
        store.reload()
        XCTAssertEqual(store.notebooks.first?.title, "Z")
    }

    func testCreateNotebookFromTextDocument() async throws {
        let store = makeStore()
        let src = tempDir().appendingPathComponent("ghi chú.txt")
        try "Xin chào\nĐây là tài liệu thử.".write(to: src, atomically: true, encoding: .utf8)
        let id = try await store.createNotebook(fromDocument: src)
        let nb = try store.load(id)
        XCTAssertEqual(nb.title, "ghi chú")
        XCTAssertGreaterThanOrEqual(nb.pages.count, 1)
        if case .pdf = nb.pages[0].background {} else { XCTFail("trang phải có nền PDF") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.thumbnailURL(for: id).path))
    }

    func testCreateNotebookFromBadDocumentCleansUp() async throws {
        let store = makeStore()
        let src = tempDir().appendingPathComponent("rong.txt")
        try Data().write(to: src)
        do {
            _ = try await store.createNotebook(fromDocument: src)
            XCTFail("phải lỗi")
        } catch {}
        let dirs = try FileManager.default.contentsOfDirectory(atPath: store.root.path)
        XCTAssertTrue(dirs.isEmpty, "thư mục dở dang phải bị xoá: \(dirs)")
    }

    func testWhiteboardThumbnailRendersContentBounds() throws {
        let store = makeStore()
        var page = Page(size: Page.whiteboardNominalSize, background: .paper(.dotted))
        page.strokes = [Fixtures.stroke([(5000, 5000), (5400, 5100)], width: 6)]
        let nb = Notebook(id: UUID(), title: "w", created: Date(), modified: Date(), pages: [page], kind: .whiteboard)
        let assets = AssetStore(notebookFolder: tempDir())
        let png = try XCTUnwrap(PageRenderer.thumbnailPNG(for: nb, assets: assets, width: 320))
        let img = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual(img.pixelsWide, 320)
        // vùng nội dung ~ (400+80+12)x(100+80+12) → cao ≈ 320 * 192/492 ≈ 125
        XCTAssertLessThan(img.pixelsHigh, 200)
        XCTAssertGreaterThan(img.pixelsHigh, 80)
        _ = store
    }

    func testContentBounds() {
        var page = Page(size: Page.whiteboardNominalSize, background: .paper(.blank))
        XCTAssertNil(PageRenderer.contentBounds(of: page))
        page.strokes = [Fixtures.stroke([(0, 0), (10, 10)], width: 2)]
        page.elements = [PageElement(frame: CGRect(x: 100, y: 100, width: 50, height: 50), content: .image(asset: "x"))]
        let b = PageRenderer.contentBounds(of: page)
        XCTAssertNotNil(b)
        XCTAssertTrue(b!.contains(CGRect(x: 100, y: 100, width: 50, height: 50)))
        XCTAssertTrue(b!.contains(CGPoint(x: 0, y: 0)))
    }
}
