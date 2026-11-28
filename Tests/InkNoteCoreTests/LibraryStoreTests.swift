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

    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let day: TimeInterval = 86_400

    private func make(_ store: LibraryStore, _ title: String) throws -> UUID {
        try store.createNotebook(title: title, style: .lined, size: .a4Portrait, paperColor: .white)
    }

    private func deletedFile(_ store: LibraryStore, _ id: UUID) -> URL {
        store.trashFolder(for: id).appendingPathComponent(LibraryTrash.deletedFile)
    }

    func testDelete() throws {
        let store = makeStore()
        let x = try make(store, "X")
        let y = try make(store, "Y")
        XCTAssertTrue(store.delete(x, now: now))
        XCTAssertEqual(store.notebooks.map(\.id), [y])
        XCTAssertEqual(store.trashed.map(\.id), [x])
        XCTAssertEqual(store.trashed[0].deletedAt, now)
        XCTAssertEqual(store.trashed[0].meta.title, "X")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.folder(for: x).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.trashFolder(for: x).path))
        let data = try Data(contentsOf: deletedFile(store, x))
        struct D: Decodable { var deletedAt: Date }
        XCTAssertEqual(try JSONDecoder().decode(D.self, from: data).deletedAt, now)
    }

    func testDeleteMissingNotebookReturnsFalse() {
        let store = makeStore()
        XCTAssertFalse(store.delete(UUID(), now: now))
        XCTAssertTrue(store.trashed.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.trashRoot.path))
    }

    func testTrashSurvivesReload() throws {
        let store = makeStore()
        let x = try make(store, "X")
        store.delete(x, now: now)
        let again = LibraryStore(root: store.root, moveToTrash: false)
        XCTAssertEqual(again.trashed.map(\.id), [x])
        XCTAssertEqual(again.trashed[0].deletedAt, now)
        XCTAssertEqual(again.trashed[0].meta.kind, store.trashed[0].meta.kind)
        XCTAssertTrue(again.notebooks.isEmpty)
    }

    func testRestoreBringsBackWithOriginalModifiedDate() throws {
        let store = makeStore()
        let x = try make(store, "X")
        let modified = try XCTUnwrap(store.notebooks.first { $0.id == x }).modified
        store.delete(x, now: now)
        XCTAssertEqual(store.restore(x), .restored)
        XCTAssertEqual(store.notebooks.first { $0.id == x }?.modified, modified)
        XCTAssertTrue(store.trashed.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.trashFolder(for: x).path))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: store.folder(for: x).appendingPathComponent(LibraryTrash.deletedFile).path))
    }

    func testRestoreRefusesWhenLibraryHasSameID() throws {
        let store = makeStore()
        let x = try make(store, "X")
        store.delete(x, now: now)
        try FileManager.default.copyItem(at: store.trashFolder(for: x), to: store.folder(for: x))
        XCTAssertEqual(store.restore(x), .alreadyInLibrary)
        XCTAssertEqual(store.trashed.map(\.id), [x])
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.trashFolder(for: x).path))
    }

    func testRestoreOfUnknownIDFails() {
        XCTAssertEqual(makeStore().restore(UUID()), .failed)
    }

    func testPurgeRemovesOutright() throws {
        let store = makeStore()
        let x = try make(store, "X")
        let y = try make(store, "Y")
        store.delete(x, now: now)
        store.delete(y, now: now)
        XCTAssertTrue(store.purge(x))
        XCTAssertEqual(store.trashed.map(\.id), [y])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.trashFolder(for: x).path))
        XCTAssertTrue(store.purge(x))
    }

    func testEmptyTrashPurgesEverythingAndKeepsLiveNotebooks() throws {
        let store = makeStore()
        let x = try make(store, "X")
        let y = try make(store, "Y")
        let z = try make(store, "Z")
        store.delete(x, now: now)
        store.delete(y, now: now)
        XCTAssertEqual(store.emptyTrash(), 2)
        XCTAssertTrue(store.trashed.isEmpty)
        XCTAssertEqual(store.notebooks.map(\.id), [z])
    }

    func testPurgeExpiredBoundaryIsThirtyDaysInclusive() throws {
        let store = makeStore()
        let a = try make(store, "A")
        let b = try make(store, "B")
        let c = try make(store, "C")
        store.delete(a, now: now - 30 * day)
        store.delete(b, now: now - 30 * day + 60)
        store.delete(c, now: now - 31 * day)
        XCTAssertEqual(Set(store.purgeExpired(now: now)), [a, c])
        XCTAssertEqual(store.trashed.map(\.id), [b])
    }

    func testMissingDeletedFileUsesFolderModificationDate() throws {
        let store = makeStore()
        let x = try make(store, "X")
        store.delete(x, now: now)
        try FileManager.default.removeItem(at: deletedFile(store, x))
        try FileManager.default.setAttributes([.modificationDate: now - 40 * day], ofItemAtPath: store.trashFolder(for: x).path)
        store.reload()
        XCTAssertEqual(store.trashed[0].deletedAt.timeIntervalSince(now - 40 * day), 0, accuracy: 1)
        XCTAssertEqual(store.purgeExpired(now: now), [x])
    }

    func testCorruptDeletedFileUsesFolderModificationDate() throws {
        let store = makeStore()
        let x = try make(store, "X")
        store.delete(x, now: now)
        try Data("{oops".utf8).write(to: deletedFile(store, x))
        try FileManager.default.setAttributes([.modificationDate: now - 5 * day], ofItemAtPath: store.trashFolder(for: x).path)
        store.reload()
        XCTAssertEqual(store.trashed[0].deletedAt.timeIntervalSince(now - 5 * day), 0, accuracy: 1)
        XCTAssertTrue(store.purgeExpired(now: now).isEmpty)
        XCTAssertEqual(store.trashed.count, 1)
    }

    func testDeleteReplacesStaleTrashedCopy() throws {
        let store = makeStore()
        let x = try make(store, "X")
        try FileManager.default.createDirectory(at: store.trashRoot, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: store.folder(for: x), to: store.trashFolder(for: x))
        let marker = store.trashFolder(for: x).appendingPathComponent("stale.txt")
        try "stale".write(to: marker, atomically: true, encoding: .utf8)
        XCTAssertTrue(store.delete(x, now: now))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertEqual(store.trashed.count, 1)
        XCTAssertEqual(store.trashed[0].deletedAt, now)
    }

    func testSnapshotMayRunRequiresDirRootEnvAndNonUserLibrary() {
        let user = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/InkNote")
        let temp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("snaplib")
        XCTAssertTrue(LibraryStore.isUserLibrary(user))
        XCTAssertFalse(LibraryStore.isUserLibrary(temp))
        XCTAssertTrue(LibraryStore.snapshotMayRun(snapshotDirSet: true, libraryRootEnv: temp.path, root: temp))
        XCTAssertFalse(LibraryStore.snapshotMayRun(snapshotDirSet: false, libraryRootEnv: temp.path, root: temp))
        XCTAssertFalse(LibraryStore.snapshotMayRun(snapshotDirSet: true, libraryRootEnv: nil, root: temp))
        XCTAssertFalse(LibraryStore.snapshotMayRun(snapshotDirSet: true, libraryRootEnv: "  ", root: temp))
        XCTAssertFalse(LibraryStore.snapshotMayRun(snapshotDirSet: true, libraryRootEnv: temp.path, root: user))
    }

    func testDaysLeftCountsDownFromThirty() {
        let m = NotebookMeta(id: UUID(), title: "T", modified: now, pageCount: 1)
        let t = TrashedNotebook(meta: m, deletedAt: now)
        XCTAssertEqual(t.daysLeft(now: now), 30)
        XCTAssertEqual(t.daysLeft(now: now + 0.5 * day), 30)
        XCTAssertEqual(t.daysLeft(now: now + day), 29)
        XCTAssertEqual(t.daysLeft(now: now + 29.5 * day), 1)
        XCTAssertEqual(t.daysLeft(now: now + 30 * day), 1)
        XCTAssertEqual(t.daysLeft(now: now - 2 * day), 30)
        XCTAssertTrue(t.isExpired(now: now + 30 * day))
        XCTAssertFalse(t.isExpired(now: now + 30 * day - 1))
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

    // MARK: - createWhiteboard(fromImages:)

    private func dirEntries(_ url: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    func testWhiteboardFromImagesLayout() async throws {
        let src = tempDir("src")
        let a = src.appendingPathComponent("Ảnh 1.png"), b = src.appendingPathComponent("b.png")
        try Fixtures.png(width: 400, height: 300).write(to: a)
        try Fixtures.png(width: 4000, height: 3000).write(to: b)
        let lib = makeStore()
        let r = try await lib.createWhiteboard(fromImages: [a, b])
        XCTAssertTrue(r.unreadable.isEmpty)
        XCTAssertTrue(lib.notebooks.contains { $0.id == r.id })
        let nb = try lib.load(r.id)
        XCTAssertEqual(nb.kind, .whiteboard)
        XCTAssertEqual(nb.title, "Ảnh 1")
        XCTAssertEqual(nb.pages.count, 1)
        let els = nb.pages[0].elements
        XCTAssertEqual(els.count, 2)
        XCTAssertEqual(els[0].frame, CGRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertEqual(els[1].frame, CGRect(x: 0, y: 324, width: 800, height: 600))
        let assets = AssetStore(notebookFolder: lib.folder(for: r.id))
        for e in els {
            guard case .image(let name) = e.content else { return XCTFail("image expected") }
            XCTAssertTrue(FileManager.default.fileExists(atPath: assets.url(for: name).path))
        }
    }

    func testWhiteboardFromImagesSkipsUnreadable() async throws {
        let src = tempDir("src")
        let bad = src.appendingPathComponent("bad.png"), ok = src.appendingPathComponent("ok.png")
        try Data((0..<64).map { _ in UInt8.random(in: 0...255) }).write(to: bad)
        try Fixtures.png(width: 50, height: 40).write(to: ok)
        let lib = makeStore()
        let r = try await lib.createWhiteboard(fromImages: [bad, ok])
        XCTAssertEqual(r.unreadable, [bad])
        let nb = try lib.load(r.id)
        XCTAssertEqual(nb.title, "ok")
        XCTAssertEqual(nb.pages[0].elements.count, 1)
        XCTAssertEqual(dirEntries(lib.folder(for: r.id).appendingPathComponent("assets")).count, 1)
    }

    func testWhiteboardFromImagesAllUnreadableLeavesNothing() async throws {
        let src = tempDir("src")
        let bad = src.appendingPathComponent("bad.png")
        try Data([1, 2, 3, 4]).write(to: bad)
        let lib = makeStore()
        let before = dirEntries(lib.root)
        do {
            _ = try await lib.createWhiteboard(fromImages: [bad])
            XCTFail("phải ném lỗi")
        } catch ImportError.unreadable {
        } catch { XCTFail("sai lỗi: \(error)") }
        XCTAssertEqual(dirEntries(lib.root), before)
        do {
            _ = try await lib.createWhiteboard(fromImages: [])
            XCTFail("phải ném lỗi")
        } catch ImportError.empty {
        } catch { XCTFail("sai lỗi: \(error)") }
    }
}
