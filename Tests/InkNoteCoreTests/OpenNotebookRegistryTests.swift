import Combine
import XCTest
@testable import InkNoteCore

@MainActor
final class OpenNotebookRegistryTests: XCTestCase {
    private var lib: LibraryStore!

    override func setUp() async throws {
        lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
    }

    private struct LoadError: Error {}

    /// Cổng để treo `load` cho tới khi test cho chạy tiếp.
    private final class Gate {
        var continuation: CheckedContinuation<Void, Never>?
        func wait() async { await withCheckedContinuation { continuation = $0 } }
        func open() { continuation?.resume(); continuation = nil }
    }

    private func makeEditor() throws -> NotebookEditor {
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        return try NotebookEditor(id: id, library: lib)
    }

    private func lockFolder(_ ed: NotebookEditor) throws {
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: ed.folder.path)
        addTeardownBlock { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ed.folder.path) }
    }

    private func unlockFolder(_ ed: NotebookEditor) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ed.folder.path)
    }

    /// Chờ tới khi `load` của tác vụ đang treo đã chạy tới cổng.
    private func waitForGate(_ g: Gate) async {
        while g.continuation == nil { await Task.yield() }
    }

    func testClaimThenSecondClaimReportsOwner() {
        let r = OpenNotebookRegistry(), n = UUID(), a = UUID(), b = UUID()
        XCTAssertEqual(r.claim(n, for: a), .claimed)
        XCTAssertEqual(r.claim(n, for: a), .claimed)
        XCTAssertEqual(r.claim(n, for: b), .alreadyOpen(tab: a))
    }

    func testSecondOpenDuringLoadReportsOwnerAndSkipsLoad() async {
        let r = OpenNotebookRegistry(), n = UUID(), a = UUID(), b = UUID()
        let gate = Gate()
        let first = Task { @MainActor in await r.open(n, in: a) { await gate.wait(); return 1 } }
        await waitForGate(gate)
        var bLoads = 0
        let second = await r.open(n, in: b) { bLoads += 1; return 2 }
        guard case .alreadyOpen(let owner) = second else { return XCTFail("expected alreadyOpen") }
        XCTAssertEqual(owner, a)
        XCTAssertEqual(bLoads, 0)
        gate.open()
        guard case .opened(let v) = await first.value else { return XCTFail("expected opened") }
        XCTAssertEqual(v, 1)
        XCTAssertEqual(r.owner(of: n), a)
    }

    func testFailedLoadReleases() async {
        let r = OpenNotebookRegistry(), n = UUID(), a = UUID()
        let out = await r.open(n, in: a) { () async throws -> Int in throw LoadError() }
        guard case .failed = out else { return XCTFail("expected failed") }
        XCTAssertNil(r.owner(of: n))
    }

    func testReleaseAllDuringLoadAbandonsAndFreesNotebook() async {
        let r = OpenNotebookRegistry(), n = UUID(), a = UUID()
        let gate = Gate()
        let task = Task { @MainActor in await r.open(n, in: a) { await gate.wait(); return 7 } }
        await waitForGate(gate)
        XCTAssertEqual(r.owner(of: n), a)
        r.releaseAll(tab: a)
        gate.open()
        guard case .abandoned(let v) = await task.value else { return XCTFail("expected abandoned") }
        XCTAssertEqual(v, 7)
        XCTAssertNil(r.owner(of: n))
    }

    func testReleaseByOtherTabIsNoOp() {
        let r = OpenNotebookRegistry(), n = UUID(), a = UUID(), b = UUID()
        _ = r.claim(n, for: a)
        r.release(n, from: b)
        XCTAssertEqual(r.owner(of: n), a)
        r.release(n, from: a)
        XCTAssertNil(r.owner(of: n))
    }

    func testCloseIfSavedKeepsEditorOpenWhenSaveFails() throws {
        let ed = try makeEditor()
        ed.addStroke(Fixtures.line(from: 0, to: 100, y: 50), to: ed.notebook.pages[0].id)
        try lockFolder(ed)
        XCTAssertFalse(ed.closeIfSaved())
        XCTAssertFalse(ed.isClosed)
        XCTAssertTrue(ed.isDirty)
        try unlockFolder(ed)
        XCTAssertTrue(ed.closeIfSaved())
        XCTAssertTrue(ed.isClosed)
    }

    func testDidSaveFiresOnSuccessfulSave() throws {
        let ed = try makeEditor()
        var count = 0
        let sub = ed.didSave.sink { count += 1 }
        ed.addStroke(Fixtures.line(from: 0, to: 100, y: 50), to: ed.notebook.pages[0].id)
        ed.saveNow(sync: true)
        XCTAssertEqual(count, 1)
        sub.cancel()
    }

    func testDuplicateOfOpenNotebookIncludesUnsavedStroke() async throws {
        let ed = try makeEditor()
        ed.addStroke(Fixtures.line(from: 0, to: 100, y: 50), to: ed.notebook.pages[0].id)
        let ok = await lib.duplicate(ed.id, flushing: ed)
        XCTAssertTrue(ok)
        let other = try XCTUnwrap(lib.notebooks.first { $0.id != ed.id })
        XCTAssertEqual(try lib.load(other.id).pages[0].strokes.count, 1)
    }

    func testDuplicateRefusesWhenFlushFails() async throws {
        let ed = try makeEditor()
        ed.addStroke(Fixtures.line(from: 0, to: 100, y: 50), to: ed.notebook.pages[0].id)
        let before = lib.notebooks.count
        try lockFolder(ed)
        let ok = await lib.duplicate(ed.id, flushing: ed)
        XCTAssertFalse(ok)
        XCTAssertEqual(lib.notebooks.count, before)
    }

    func testSecondOpenFromSameTabDuringLoadDoesNotLoadAgain() async {
        let r = OpenNotebookRegistry(), n = UUID(), a = UUID()
        let gate = Gate()
        let first = Task { @MainActor in await r.open(n, in: a) { await gate.wait(); return 1 } }
        await waitForGate(gate)
        var loads = 0
        let second = await r.open(n, in: a) { loads += 1; return 2 }
        guard case .alreadyOpen(let owner) = second else { return XCTFail("expected alreadyOpen") }
        XCTAssertEqual(owner, a)
        XCTAssertEqual(loads, 0)
        gate.open()
        guard case .opened = await first.value else { return XCTFail("expected opened") }
    }

    func testFailedReopenFromOwnerKeepsExistingClaim() async {
        let r = OpenNotebookRegistry(), n = UUID(), a = UUID()
        XCTAssertEqual(r.claim(n, for: a), .claimed)   // sổ đã mở trong tab a
        var loads = 0
        let out = await r.open(n, in: a) { () async throws -> Int in loads += 1; throw LoadError() }
        guard case .alreadyOpen = out else { return XCTFail("expected alreadyOpen") }
        XCTAssertEqual(loads, 0)
        XCTAssertEqual(r.owner(of: n), a)
    }

    func testDidSaveFiresOnceWhenAsyncSaveCompletesAfterFlushAndNotAfterClose() async throws {
        let ed = try makeEditor()
        var count = 0
        let sub = ed.didSave.sink { count += 1 }
        ed.addStroke(Fixtures.line(from: 0, to: 100, y: 50), to: ed.notebook.pages[0].id)
        ed.saveNow()                    // ghi async đang chạy
        XCTAssertTrue(ed.flushAll())    // ghi đồng bộ hoàn tất trước
        let afterFlush = count
        try await Task.sleep(nanoseconds: 300_000_000)   // để completion async chạy
        XCTAssertEqual(afterFlush, 1)
        XCTAssertEqual(count, 1)
        ed.close()
        XCTAssertEqual(count, 1)
        sub.cancel()
    }
}
