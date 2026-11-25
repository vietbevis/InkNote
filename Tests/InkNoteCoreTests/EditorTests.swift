import AppKit
import XCTest
@testable import InkNoteCore

@MainActor
final class MockHost: PageCanvasHost {
    let pageID: UUID
    var redraws = 0
    var commits = 0
    var toolChanges = 0
    init(_ id: UUID) { pageID = id }
    func setNeedsRedraw(_ rect: CGRect?) { redraws += 1 }
    func commitTextEditing() { commits += 1 }
    func toolChanged() { toolChanges += 1 }
}

@MainActor
final class EditorTests: XCTestCase {
    private var lib: LibraryStore!

    override func setUp() async throws {
        lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
    }

    private func makeEditor() throws -> NotebookEditor {
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        return try NotebookEditor(id: id, library: lib)
    }

    func testAddStrokeUndoRedo() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        XCTAssertFalse(ed.canUndo)
        let s = Fixtures.line(from: 0, to: 50, y: 10)
        ed.addStroke(s, to: pid)
        XCTAssertEqual(ed.notebook.pages[0].strokes.count, 1)
        XCTAssertTrue(ed.canUndo)
        ed.undo()
        XCTAssertEqual(ed.notebook.pages[0].strokes.count, 0)
        XCTAssertTrue(ed.canRedo)
        ed.redo()
        XCTAssertEqual(ed.notebook.pages[0].strokes.map(\.id), [s.id])
        XCTAssertFalse(ed.canRedo)
    }

    func testEraseGestureIsOneUndoStep() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        for i in 0..<5 { ed.addStroke(Fixtures.line(from: 0, to: 100, y: CGFloat(20 * i + 10)), to: pid) }
        let before = Fixtures.canonical(ed.notebook.pages[0])
        ed.eraserMode = .partial
        ed.beginGesture(on: pid)
        for i in 0..<5 {
            XCTAssertNotNil(ed.erase(on: pid, samples: [CGPoint(x: 50, y: CGFloat(20 * i + 10))], radius: 5))
        }
        ed.endGesture()
        XCTAssertEqual(ed.notebook.pages[0].strokes.count, 10)
        ed.undo()
        XCTAssertEqual(Fixtures.canonical(ed.notebook.pages[0]), before)
        ed.redo()
        XCTAssertEqual(ed.notebook.pages[0].strokes.count, 10)
    }

    func testEraseWholeStrokeAndNoHit() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        ed.addStroke(Fixtures.line(from: 0, to: 100, y: 10), to: pid)
        ed.eraserMode = .stroke
        XCTAssertNil(ed.erase(on: pid, samples: [CGPoint(x: 50, y: 300)], radius: 5))
        ed.beginGesture(on: pid)
        XCTAssertNotNil(ed.erase(on: pid, samples: [CGPoint(x: 50, y: 10)], radius: 5))
        ed.endGesture()
        XCTAssertTrue(ed.notebook.pages[0].strokes.isEmpty)
        ed.undo()
        XCTAssertEqual(ed.notebook.pages[0].strokes.count, 1)
    }

    func testTranslateSelection() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        let s = Fixtures.line(from: 0, to: 10, y: 0)
        ed.addStroke(s, to: pid)
        ed.select(on: pid, strokes: [s.id], elements: [])
        ed.translateSelection(by: CGSize(width: 5, height: 7))
        let moved = ed.notebook.pages[0].strokes[0]
        XCTAssertEqual(moved.points[0].x, 5, accuracy: 1e-4)
        XCTAssertEqual(moved.points[0].y, 7, accuracy: 1e-4)
        XCTAssertEqual(ed.selection?.strokeIDs, [moved.id])
        ed.undo()
        XCTAssertEqual(ed.notebook.pages[0].strokes[0].id, s.id)
        XCTAssertEqual(ed.notebook.pages[0].strokes[0].points[0].x, 0, accuracy: 1e-4)
    }

    func testDuplicateAndDeleteSelectionAndRecolor() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        let s = Fixtures.line(from: 0, to: 10, y: 0)
        ed.addStroke(s, to: pid)
        ed.select(on: pid, strokes: [s.id], elements: [])
        ed.duplicateSelection()
        XCTAssertEqual(ed.notebook.pages[0].strokes.count, 2)
        XCTAssertEqual(ed.selection?.strokeIDs.count, 1)
        ed.recolorSelection(RGBA.penPalette[2])
        XCTAssertEqual(ed.notebook.pages[0].strokes[1].color, RGBA.penPalette[2])
        XCTAssertEqual(ed.notebook.pages[0].strokes[0].color, .ink)
        ed.deleteSelection()
        XCTAssertEqual(ed.notebook.pages[0].strokes.count, 1)
        ed.undo(); ed.undo(); ed.undo()
        XCTAssertEqual(ed.notebook.pages[0].strokes.count, 1)
        XCTAssertFalse(ed.canUndo == false && ed.notebook.pages[0].strokes.count != 1)
    }

    func testDeletePageKeepsAtLeastOne() throws {
        let ed = try makeEditor()
        ed.deletePage(at: 0)
        XCTAssertEqual(ed.notebook.pages.count, 1)
        XCTAssertNotNil(ed.errorMessage)
        ed.addPage()
        XCTAssertEqual(ed.notebook.pages.count, 2)
        ed.deletePage(at: 1)
        XCTAssertEqual(ed.notebook.pages.count, 1)
        ed.undo()
        XCTAssertEqual(ed.notebook.pages.count, 2)
        ed.undo()
        XCTAssertEqual(ed.notebook.pages.count, 1)
    }

    func testDuplicateAndMovePage() throws {
        let ed = try makeEditor()
        let first = ed.notebook.pages[0].id
        ed.duplicatePage(at: 0)
        XCTAssertEqual(ed.notebook.pages.count, 2)
        XCTAssertNotEqual(ed.notebook.pages[1].id, first)
        ed.movePage(from: 1, by: -1)
        XCTAssertNotEqual(ed.notebook.pages[0].id, first)
    }

    func testWhiteboardOpensWithOnePage() throws {
        let id = try lib.createWhiteboard(title: "b")
        let ed = try NotebookEditor(id: id, library: lib)
        XCTAssertEqual(ed.notebook.pages.count, 1)
        XCTAssertTrue(ed.notebook.isWhiteboard)
    }

    func testCommitTextCreatesEditsAndRemoves() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        let eid = UUID()
        let frame = CGRect(x: 10, y: 10, width: 100, height: 20)
        ed.commitText(on: pid, id: eid, content: TextContent(string: "  ", fontSize: 16, color: .ink), frame: frame)
        XCTAssertTrue(ed.notebook.pages[0].elements.isEmpty)
        ed.commitText(on: pid, id: eid, content: TextContent(string: "a", fontSize: 16, color: .ink), frame: frame)
        ed.commitText(on: pid, id: eid, content: TextContent(string: "b", fontSize: 16, color: .ink), frame: frame)
        XCTAssertEqual(ed.notebook.pages[0].elements.count, 1)
        ed.commitText(on: pid, id: eid, content: TextContent(string: "", fontSize: 16, color: .ink), frame: frame)
        XCTAssertTrue(ed.notebook.pages[0].elements.isEmpty)
        ed.undo()
        XCTAssertEqual(ed.notebook.pages[0].elements.count, 1)
    }

    func testStrokeIndicesTrackEditsIncludingAppendAndErase() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        let everywhere = CGRect(x: -10, y: -10, width: 1000, height: 1000)
        XCTAssertEqual(ed.strokeIndices(on: pid, in: everywhere), [])
        ed.addStroke(Fixtures.line(from: 0, to: 50, y: 10), to: pid)
        ed.addStroke(Fixtures.line(from: 600, to: 650, y: 700), to: pid)
        XCTAssertEqual(ed.strokeIndices(on: pid, in: CGRect(x: 0, y: 0, width: 60, height: 30)), [0])
        XCTAssertEqual(ed.strokeIndices(on: pid, in: everywhere), [0, 1])
        ed.eraserMode = .stroke
        ed.beginGesture(on: pid)
        _ = ed.erase(on: pid, samples: [CGPoint(x: 25, y: 10)], radius: 4)
        ed.endGesture()
        XCTAssertEqual(ed.strokeIndices(on: pid, in: everywhere), [0])
        ed.undo()
        XCTAssertEqual(ed.strokeIndices(on: pid, in: everywhere), [0, 1])
    }

    func testHostRegistry() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        let host = MockHost(pid)
        ed.register(host)
        ed.refresh(pid)
        XCTAssertEqual(host.redraws, 1)
        ed.endAllTextEditing()
        XCTAssertEqual(host.commits, 1)
        ed.tool = .eraser
        XCTAssertEqual(host.toolChanges, 1)
        ed.unregister(pageID: pid)
        ed.refresh(pid)
        XCTAssertEqual(host.redraws, 1)
    }

    func testSaveOnlyWhenDirtyAndWritesToDisk() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        let file = ed.folder.appendingPathComponent("notebook.json")
        try FileManager.default.removeItem(at: file)
        ed.saveNow(sync: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "không dirty → không ghi")
        ed.addStroke(Fixtures.line(from: 0, to: 10, y: 5), to: pid)
        XCTAssertTrue(ed.isDirty)
        ed.saveNow(sync: true)
        XCTAssertFalse(ed.isDirty)
        let back = try NotebookIO.read(from: ed.folder)
        XCTAssertEqual(back.pages[0].strokes.count, 1)
    }

    func testInsertDocumentsAsync() async throws {
        let ed = try makeEditor()
        let src = tempDir("src").appendingPathComponent("p.pdf")
        try Fixtures.pdf(pages: 3).write(to: src)
        await ed.insertDocuments([src], after: 0)
        XCTAssertEqual(ed.notebook.pages.count, 4)
        XCTAssertNil(ed.busyMessage)
        let bad = tempDir("src").appendingPathComponent("bad.pdf")
        try Data("x".utf8).write(to: bad)
        await ed.insertDocuments([bad], after: 0)
        XCTAssertNotNil(ed.errorMessage)
        XCTAssertEqual(ed.notebook.pages.count, 4)
    }

    func testExportPDFAsync() async throws {
        let ed = try makeEditor()
        ed.addPage()
        let out = tempDir("out").appendingPathComponent("o.pdf")
        try await ed.exportPDF(to: out)
        XCTAssertNil(ed.busyMessage)
        let doc = try XCTUnwrap(CGPDFDocument(out as CFURL))
        XCTAssertEqual(doc.numberOfPages, 2)
        XCTAssertNotNil(ed.pagePNGData(at: 0, scale: 1))
        XCTAssertNil(ed.pagePNGData(at: 9))
    }
}

// MARK: - Lưu / đóng / nhập sau khi đóng (review C1, I1, I2, M1, M2)

@MainActor
final class EditorSaveTests: XCTestCase {
    private var lib: LibraryStore!

    override func setUp() async throws {
        lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
    }

    private func makeEditor() throws -> NotebookEditor {
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        return try NotebookEditor(id: id, library: lib)
    }

    private func strokeCountOnDisk(_ ed: NotebookEditor) throws -> Int {
        try NotebookIO.read(from: ed.folder).pages[0].strokes.count
    }

    func testSyncSaveWaitsForInFlightAsyncSaveEvenWhenNotDirty() throws {
        let ed = try makeEditor()
        ed.beforeWriteHook = { Thread.sleep(forTimeInterval: 0.4) }
        ed.addStroke(Fixtures.line(from: 0, to: 10, y: 5), to: ed.notebook.pages[0].id)
        ed.saveNow()                      // async, đang chạy
        ed.saveNow(sync: true)            // phải chờ xong dù không còn dirty
        XCTAssertEqual(try strokeCountOnDisk(ed), 1)
    }

    func testCloseWaitsAndReopenReadsFreshFile() throws {
        let ed = try makeEditor()
        ed.beforeWriteHook = { Thread.sleep(forTimeInterval: 0.4) }
        ed.addStroke(Fixtures.line(from: 0, to: 10, y: 5), to: ed.notebook.pages[0].id)
        ed.saveNow()
        ed.close()
        XCTAssertTrue(ed.isClosed)
        let again = try NotebookEditor(id: ed.id, library: lib)
        XCTAssertEqual(again.notebook.pages[0].strokes.count, 1)
    }

    func testFailedWriteKeepsDirtyAndIsRetried() throws {
        let ed = try makeEditor()
        ed.addStroke(Fixtures.line(from: 0, to: 10, y: 5), to: ed.notebook.pages[0].id)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: ed.folder.path)
        addTeardownBlock { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ed.folder.path) }
        ed.saveNow(sync: true)
        XCTAssertTrue(ed.isDirty, "ghi lỗi → vẫn dirty")
        XCTAssertEqual(try strokeCountOnDisk(ed), 0)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ed.folder.path)
        ed.close()                        // đóng phải thử lưu lại
        XCTAssertFalse(ed.isDirty)
        XCTAssertEqual(try strokeCountOnDisk(ed), 1)
    }

    func testSaveStatusTransitions() throws {
        let ed = try makeEditor()
        XCTAssertEqual(ed.saveStatus.state, .saved)
        ed.addStroke(Fixtures.line(from: 0, to: 10, y: 5), to: ed.notebook.pages[0].id)
        XCTAssertEqual(ed.saveStatus.state, .unsaved)
        ed.saveNow(sync: true)
        XCTAssertEqual(ed.saveStatus.state, .saved)
    }

    func testSaveStatusFailedThenRetrySucceeds() throws {
        let ed = try makeEditor()
        ed.addStroke(Fixtures.line(from: 0, to: 10, y: 5), to: ed.notebook.pages[0].id)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: ed.folder.path)
        addTeardownBlock { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ed.folder.path) }
        ed.saveNow(sync: true)
        XCTAssertEqual(ed.saveStatus.state, .failed)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ed.folder.path)
        ed.saveNow(sync: true)
        XCTAssertEqual(ed.saveStatus.state, .saved)
    }

    func testSaveStatusAsyncFailureReportsBack() async throws {
        let ed = try makeEditor()
        ed.addStroke(Fixtures.line(from: 0, to: 10, y: 5), to: ed.notebook.pages[0].id)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: ed.folder.path)
        addTeardownBlock { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ed.folder.path) }
        ed.saveNow()
        XCTAssertEqual(ed.saveStatus.state, .saving)
        for _ in 0..<100 where ed.saveStatus.state == .saving { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(ed.saveStatus.state, .failed)
    }

    func testSaveStatusEditDuringAsyncSaveEndsUnsaved() async throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        ed.beforeWriteHook = { Thread.sleep(forTimeInterval: 0.3) }
        ed.addStroke(Fixtures.line(from: 0, to: 10, y: 5), to: pid)
        ed.saveNow()
        XCTAssertEqual(ed.saveStatus.state, .saving)
        ed.addStroke(Fixtures.line(from: 0, to: 10, y: 9), to: pid)   // sửa giữa lúc ghi
        XCTAssertEqual(ed.saveStatus.state, .unsaved)
        try await Task.sleep(nanoseconds: 700_000_000)                // lần ghi cũ xong
        XCTAssertEqual(ed.saveStatus.state, .unsaved)
        XCTAssertTrue(ed.isDirty)
    }

    func testInsertDocumentsFinishingAfterCloseDoesNotTouchNotebook() async throws {
        let ed = try makeEditor()
        let src = tempDir("src").appendingPathComponent("p.pdf")
        try Fixtures.pdf(pages: 2).write(to: src)
        let task = Task { await ed.insertDocuments([src], after: 0) }
        ed.close()
        await task.value
        XCTAssertEqual(ed.notebook.pages.count, 1)
        XCTAssertFalse(ed.isDirty)
        XCTAssertEqual(try NotebookIO.read(from: ed.folder).pages.count, 1)
        XCTAssertNil(ed.busyMessage)
    }

    func testEditDuringEraseGestureDoesNotDuplicateStrokesOnUndo() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        for i in 0..<3 { ed.addStroke(Fixtures.line(from: 0, to: 100, y: CGFloat(20 * i + 10)), to: pid) }
        let before = Fixtures.canonical(ed.notebook.pages[0])
        ed.eraserMode = .stroke
        ed.beginGesture(on: pid)
        XCTAssertNotNil(ed.erase(on: pid, samples: [CGPoint(x: 50, y: 10)], radius: 3))
        // Xoá nét thứ hai bằng thao tác khác (như ⌫) giữa lúc đang tẩy.
        let victim = ed.notebook.pages[0].strokes[0].id
        ed.mutatePage(pid) { $0.strokes.removeAll { $0.id == victim } }
        XCTAssertNotNil(ed.erase(on: pid, samples: [CGPoint(x: 50, y: 50)], radius: 3))
        ed.endGesture()
        XCTAssertTrue(ed.notebook.pages[0].strokes.isEmpty)
        for _ in 0..<3 { ed.undo() }   // tẩy lần 2, thao tác xen giữa, tẩy lần 1
        let ids = ed.notebook.pages[0].strokes.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "không trùng id")
        XCTAssertEqual(Fixtures.canonical(ed.notebook.pages[0]), before)
    }

    func testEraseMarksDirtyImmediately() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        ed.addStroke(Fixtures.line(from: 0, to: 100, y: 10), to: pid)
        ed.saveNow(sync: true)
        XCTAssertFalse(ed.isDirty)
        ed.beginGesture(on: pid)
        XCTAssertNotNil(ed.erase(on: pid, samples: [CGPoint(x: 50, y: 10)], radius: 3))
        XCTAssertTrue(ed.isDirty)
    }
}

@MainActor
final class EraseGridTests: XCTestCase {
    func testEraseGestureDoesNotRebuildGridPerSample() throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .blank, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        let pid = ed.notebook.pages[0].id
        for i in 0..<400 {
            ed.addStroke(Fixtures.line(from: 10, to: 60, y: CGFloat(i) * 2 + 5, n: 4), to: pid)
        }
        _ = ed.strokeIndices(on: pid, in: CGRect(x: 0, y: 0, width: 600, height: 800))
        let builds = ed.gridBuildCount
        ed.eraserMode = .stroke
        ed.beginGesture(on: pid)
        for k in 0..<40 {
            _ = ed.erase(on: pid, samples: [CGPoint(x: 30, y: CGFloat(k) * 4 + 5)], radius: 3)
            let got = ed.strokeIndices(on: pid, in: CGRect(x: 0, y: 0, width: 100, height: 200))
            let want = ed.notebook.pages[0].strokes.indices.filter { ed.notebook.pages[0].strokes[$0].bounds.intersects(CGRect(x: 0, y: 0, width: 100, height: 200)) }
            XCTAssertTrue(Set(want).isSubset(of: Set(got)))
        }
        ed.endGesture()
        XCTAssertEqual(ed.gridBuildCount, builds, "lưới không được dựng lại trong lúc kéo tẩy")
        XCTAssertLessThan(ed.notebook.pages[0].strokes.count, 400)
        let after = ed.strokeIndices(on: pid, in: CGRect(x: 0, y: 0, width: 600, height: 800))
        XCTAssertEqual(after.count, ed.notebook.pages[0].strokes.count)
        XCTAssertEqual(ed.gridBuildCount, builds + 1)
    }
}

@MainActor
final class RectHost: PageCanvasHost {
    let pageID: UUID
    var rects: [CGRect?] = []
    init(_ id: UUID) { pageID = id }
    func setNeedsRedraw(_ rect: CGRect?) { rects.append(rect) }
    func commitTextEditing() {}
    func toolChanged() {}
}

/// Mọi thay đổi nội dung (revision tăng) phải báo cho host một vùng thật: không bao giờ `.null`.
@MainActor
final class EditorDirtyRectTests: XCTestCase {
    private func setup() throws -> (NotebookEditor, UUID, RectHost) {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .blank, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        let pid = ed.notebook.pages[0].id
        let host = RectHost(pid)
        ed.register(host)
        return (ed, pid, host)
    }

    func testEraseGestureWithNoNetDiffStillReportsRect() throws {
        let (ed, pid, host) = try setup()
        let s = Fixtures.line(from: 50, to: 150, y: 100)
        ed.addStroke(s, to: pid)
        host.rects.removeAll()
        let rev = ed.revision(of: pid)
        ed.beginGesture(on: pid)
        XCTAssertNotNil(ed.erase(on: pid, samples: [CGPoint(x: 100, y: 100)], radius: 10))
        ed.addStroke(s, to: pid)            // trang trở lại y hệt → PageDiff.make == nil
        host.rects.removeAll()
        ed.endGesture()
        XCTAssertGreaterThan(ed.revision(of: pid), rev)
        XCTAssertFalse(host.rects.isEmpty, "revision đã tăng mà host không được báo")
        for r in host.rects { XCTAssertFalse(r?.isNull ?? false) }
    }

    func testEraseReportsRealRectToHost() throws {
        let (ed, pid, host) = try setup()
        let s = Fixtures.line(from: 50, to: 150, y: 100)
        ed.addStroke(s, to: pid)
        host.rects.removeAll()
        ed.beginGesture(on: pid)
        _ = ed.erase(on: pid, samples: [CGPoint(x: 100, y: 100)], radius: 10)
        XCTAssertEqual(host.rects.count, 1)
        let r = try XCTUnwrap(host.rects.first ?? nil)
        XCTAssertTrue(r.contains(s.bounds))
        ed.endGesture()
        for r in host.rects { XCTAssertFalse(r?.isNull ?? false) }
    }
}

@MainActor
final class EditorObservationTests: XCTestCase {
    private func makeEditor() throws -> NotebookEditor {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        return try NotebookEditor(id: id, library: lib)
    }

    func testZoomAndPageIndexDoNotNotifyEditorObservers() throws {
        let ed = try makeEditor()
        var editorChanges = 0, zoomChanges = 0, pageChanges = 0
        let c1 = ed.objectWillChange.sink { editorChanges += 1 }
        let c2 = ed.viewport.objectWillChange.sink { zoomChanges += 1 }
        let c3 = ed.pageCursor.objectWillChange.sink { pageChanges += 1 }
        ed.zoom = 1.5
        ed.zoom = 2
        ed.currentPageIndex = 0
        XCTAssertEqual(editorChanges, 0)
        XCTAssertEqual(zoomChanges, 2)
        XCTAssertEqual(ed.viewport.zoom, 2)
        XCTAssertEqual(pageChanges, 0)   // cùng giá trị → không phát
        _ = (c1, c2, c3)
    }

    func testStrokeCommitDoesNotNotifyEditorButPublishesRevision() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        ed.addStroke(Fixtures.line(from: 0, to: 50, y: 10), to: pid)   // lần đầu: canUndo đổi
        var editorChanges = 0
        var revisions: [UUID] = []
        let c1 = ed.objectWillChange.sink { editorChanges += 1 }
        let c2 = ed.revisionChanges.sink { revisions.append($0) }
        ed.addStroke(Fixtures.line(from: 0, to: 80, y: 30), to: pid)
        XCTAssertEqual(editorChanges, 0)
        XCTAssertEqual(revisions, [pid])
        // Cấu trúc đổi (thêm trang) thì chrome phải được báo.
        ed.addPage(after: 0)
        XCTAssertGreaterThan(editorChanges, 0)
        _ = (c1, c2)
    }

    func testTitleChangeNotifiesEditor() throws {
        let ed = try makeEditor()
        var changes = 0
        let c = ed.objectWillChange.sink { changes += 1 }
        ed.notebook.title = "Mới"
        XCTAssertGreaterThan(changes, 0)
        _ = c
    }
}
