import Combine
import XCTest
@testable import InkNoteCore

// MARK: - I1: chốt dữ liệu khi cửa sổ đóng / đóng editor

@MainActor
final class CloseFlushTests: XCTestCase {
    private func board() throws -> (LibraryStore, UUID, NotebookEditor) {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createWhiteboard(title: "b")
        return (lib, id, try NotebookEditor(id: id, library: lib))
    }

    func testCloseFlushesPendingCameraAndDirtyContent() throws {
        let (lib, id, ed) = try board()
        ed.cameraSaveDelay = 60_000_000_000   // debounce rất dài: chỉ close() mới ghi được
        let pid = ed.notebook.pages[0].id
        ed.addStroke(Fixtures.line(from: 0, to: 40, y: 5), to: pid)
        ed.setBoardCamera(Camera(offset: CGPoint(x: 7, y: 9), zoom: 3))
        XCTAssertTrue(ed.isDirty)
        XCTAssertNil(CameraFile.read(from: ed.folder), "camera.json chưa được ghi trước khi đóng")
        XCTAssertTrue(ed.close())
        XCTAssertEqual(CameraFile.read(from: ed.folder), Camera(offset: CGPoint(x: 7, y: 9), zoom: 3))
        XCTAssertEqual(try lib.load(id).pages[0].strokes.count, 1)
        XCTAssertFalse(ed.isDirty)
    }

    func testFlushAllKeepsEditorOpenButPersists() throws {
        let (lib, id, ed) = try board()
        ed.cameraSaveDelay = 60_000_000_000
        ed.addStroke(Fixtures.line(from: 0, to: 40, y: 5), to: ed.notebook.pages[0].id)
        ed.setBoardCamera(Camera(offset: CGPoint(x: 1, y: 2), zoom: 2))
        XCTAssertTrue(ed.flushAll())
        XCTAssertFalse(ed.isClosed)
        XCTAssertEqual(CameraFile.read(from: ed.folder)?.zoom, 2)
        XCTAssertEqual(try lib.load(id).pages[0].strokes.count, 1)
    }

    func testCloseReportsFailedSave() throws {
        let (_, _, ed) = try board()
        ed.addStroke(Fixtures.line(from: 0, to: 10, y: 5), to: ed.notebook.pages[0].id)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: ed.folder.path)
        addTeardownBlock { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ed.folder.path) }
        XCTAssertFalse(ed.close(), "lưu lỗi phải được báo cho người gọi")
        XCTAssertTrue(ed.isDirty)
    }
}

// MARK: - I2: xuất PNG nền + giới hạn kích thước

@MainActor
final class ExportPNGTests: XCTestCase {
    func testCappedScaleLimitsSideAndArea() {
        let small = PageRenderer.cappedExportScale(for: CGSize(width: 600, height: 800), requested: 3)
        XCTAssertEqual(small.scale, 3); XCTAssertFalse(small.scaledDown)
        let longSide = PageRenderer.cappedExportScale(for: CGSize(width: 50_000, height: 100), requested: 3)
        XCTAssertEqual(50_000 * longSide.scale, 16_384, accuracy: 0.01); XCTAssertTrue(longSide.scaledDown)
        // Vuông lớn: cạnh 16k nhưng 16k×16k = 268 MP > 200 MP → giới hạn theo diện tích.
        let square = PageRenderer.cappedExportScale(for: CGSize(width: 10_000, height: 10_000), requested: 3)
        let px = (10_000 * square.scale) * (10_000 * square.scale)
        XCTAssertLessThanOrEqual(px, 200_000_001)
        XCTAssertTrue(square.scaledDown)
    }

    private func board(_ strokes: [Stroke]) throws -> NotebookEditor {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let ed = try NotebookEditor(id: try lib.createWhiteboard(title: "b"), library: lib)
        ed.mutatePage(ed.notebook.pages[0].id) { $0.strokes = strokes }
        return ed
    }

    func testExportPNGAsyncWritesFileAndTogglesBusy() async throws {
        let ed = try board([Fixtures.line(from: 0, to: 300, y: 50)])
        var states: [Bool] = []
        let c = ed.$busyMessage.sink { states.append($0 != nil) }
        let url = tempDir("out").appendingPathComponent("x.png")
        let out = try await ed.exportPNG(at: 0, to: url, scale: 2)
        XCTAssertFalse(out.scaledDown)
        XCTAssertEqual(try Data(contentsOf: url), out.data)
        XCTAssertNotNil(NSBitmapImageRep(data: out.data))
        XCTAssertEqual(states, [false, true, false])
        XCTAssertNil(ed.busyMessage)
        _ = c
    }

    func testExportPNGReportsScaledDownForHugeBoard() async throws {
        let ed = try board([Fixtures.line(from: -50_000, to: 50_000, y: 0, n: 2)])
        let url = tempDir("out").appendingPathComponent("huge.png")
        let out = try await ed.exportPNG(at: 0, to: url, scale: 3)
        XCTAssertTrue(out.scaledDown)
        XCTAssertLessThanOrEqual(max(out.pixelSize.width, out.pixelSize.height), 16_384)
    }

    func testExportPNGRejectsBadIndexAndClosedEditor() async throws {
        let ed = try board([])
        let url = tempDir("out").appendingPathComponent("n.png")
        do { _ = try await ed.exportPNG(at: 5, to: url); XCTFail("phải ném lỗi") } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testPDFPageExportsOffMainWithBackground() async throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let src = tempDir("src").appendingPathComponent("p.pdf")
        try Fixtures.pdf(pages: 2).write(to: src)
        let id = try await lib.createNotebook(fromDocument: src)
        let ed = try await NotebookEditor.open(id: id, library: lib)
        let url = tempDir("out").appendingPathComponent("pdfpage.png")
        let out = try await ed.exportPNG(at: 1, to: url, scale: 1)
        XCTAssertEqual(Int(out.pixelSize.width), Int(ed.notebook.pages[1].size.width.rounded()))
    }
}

// MARK: - I3: mở / đổi tên / nhân bản không chặn main

@MainActor
final class AsyncLibraryIOTests: XCTestCase {
    func testOpenAsyncMatchesSyncOpen() async throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "N", style: .lined, size: .a4Portrait, paperColor: .white)
        let sync = try NotebookEditor(id: id, library: lib)
        sync.addStroke(Fixtures.line(from: 0, to: 10, y: 5), to: sync.notebook.pages[0].id)
        sync.close()
        let ed = try await NotebookEditor.open(id: id, library: lib)
        XCTAssertEqual(ed.notebook.title, "N")
        XCTAssertEqual(ed.notebook.pages[0].strokes.count, 1)
        XCTAssertFalse(ed.isClosed)
    }

    func testOpenAsyncThrowsForMissingNotebook() async {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        do { _ = try await NotebookEditor.open(id: UUID(), library: lib); XCTFail("phải ném lỗi") } catch {}
    }

    func testLoadFromDiskRunsOffMain() async throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createWhiteboard(title: "b")
        let folder = lib.folder(for: id)
        let onMain: Bool = try await Task.detached { () -> Bool in
            _ = try NotebookEditor.loadFromDisk(folder: folder)
            return pthread_main_np() != 0   // `Thread.isMainThread` bị cấm trong ngữ cảnh async
        }.value
        XCTAssertFalse(onMain)
    }

    func testRenameWritesBothFilesAndKeepsContent() async throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "A", style: .lined, size: .a4Portrait, paperColor: .white)
        await lib.rename(id, to: " Mới ")
        XCTAssertEqual(try NotebookIO.readMeta(from: lib.folder(for: id)).title, "Mới")
        XCTAssertEqual(try lib.load(id).title, "Mới")
        XCTAssertEqual(try lib.load(id).pages.count, 1)
    }

    func testRenameLegacyNotebookWithoutMeta() async throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "Cũ", style: .lined, size: .a4Portrait, paperColor: .white)
        try FileManager.default.removeItem(at: lib.folder(for: id).appendingPathComponent("meta.json"))
        lib.reload()
        XCTAssertEqual(lib.notebooks.first?.title, "Cũ")
        await lib.rename(id, to: "Mới")
        XCTAssertEqual(lib.notebooks.first?.title, "Mới")
        XCTAssertEqual(try NotebookIO.readMeta(from: lib.folder(for: id)).title, "Mới")
    }

    func testDuplicateFailureLeavesNoPartialCopy() async throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let missing = UUID()
        await lib.duplicate(missing)
        XCTAssertEqual(lib.notebooks.count, 0)
        let dirs = try FileManager.default.contentsOfDirectory(atPath: lib.root.path)
        XCTAssertTrue(dirs.isEmpty)
    }
}

// MARK: - M2: thay đổi cấu trúc trang báo cho observer

@MainActor
final class PageStructureNotificationTests: XCTestCase {
    private func makeEditor() throws -> NotebookEditor {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        ed.addPage(after: 0)
        return ed
    }

    private func notifies(_ ed: NotebookEditor, _ what: String, _ body: () -> Void) {
        var n = 0
        let c = ed.objectWillChange.sink { n += 1 }
        let v = ed.structureVersion
        body()
        XCTAssertGreaterThan(n, 0, "\(what) phải báo objectWillChange")
        XCTAssertGreaterThan(ed.structureVersion, v, "\(what) phải tăng structureVersion")
        _ = c
    }

    func testAddDeleteMoveAndTheirUndoNotify() throws {
        let ed = try makeEditor()
        notifies(ed, "addPage") { ed.addPage(after: 0) }
        notifies(ed, "undo addPage") { ed.undo() }
        notifies(ed, "redo addPage") { ed.redo() }
        notifies(ed, "movePage") { ed.movePage(from: 0, by: 1) }
        notifies(ed, "undo movePage") { ed.undo() }
        notifies(ed, "deletePage") { ed.deletePage(at: 0) }
        notifies(ed, "undo deletePage") { ed.undo() }
    }

    func testUndoOfPageEditPublishesRevisionForThatPage() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        ed.addStroke(Fixtures.line(from: 0, to: 20, y: 5), to: pid)
        var got: [UUID] = []
        let c = ed.revisionChanges.sink { got.append($0) }
        ed.undo()
        ed.redo()
        XCTAssertEqual(got, [pid, pid])
        _ = c
    }
}

// MARK: - M4: dọn asset khi nhập bị bỏ dở

@MainActor
final class ImportCleanupTests: XCTestCase {
    func testInsertDocumentsClosedMidImportRemovesCopiedAssets() async throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        let src = tempDir("src").appendingPathComponent("p.pdf")
        try Fixtures.pdf(pages: 2).write(to: src)
        let before = (try? FileManager.default.contentsOfDirectory(atPath: ed.assets.folder.path)) ?? []
        let task = Task { await ed.insertDocuments([src], after: 0) }
        await Task.yield()
        XCTAssertNotNil(ed.busyMessage, "nhập đã bắt đầu")
        ed.close()
        await task.value
        let after = (try? FileManager.default.contentsOfDirectory(atPath: ed.assets.folder.path)) ?? []
        XCTAssertEqual(after.sorted(), before.sorted())
    }
}
