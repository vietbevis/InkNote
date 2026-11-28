import XCTest
@testable import InkNoteCore

@MainActor
final class ViewPositionFileTests: XCTestCase {
    private var lib: LibraryStore!

    override func setUp() async throws {
        lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
    }

    private func notebook() throws -> (UUID, NotebookEditor) {
        let id = try lib.createNotebook(title: "n", style: .lined, size: .a4Portrait, paperColor: .white)
        return (id, try NotebookEditor(id: id, library: lib))
    }

    private let pos = NotebookViewPosition(pageIndex: 3, offsetInPage: 120.5, originX: -14, magnification: 1.75)

    func testPositionSurvivesCloseAndReopen() throws {
        let (id, ed) = try notebook()
        XCTAssertNil(ed.viewPosition, "sổ mới: chưa có vị trí → canvas fit chiều rộng, trang đầu")
        ed.setViewPosition(pos)
        XCTAssertTrue(ed.close())
        XCTAssertTrue(FileManager.default.fileExists(atPath: lib.folder(for: id).appendingPathComponent("view.json").path))
        let ed2 = try NotebookEditor(id: id, library: lib)
        XCTAssertEqual(ed2.viewPosition, pos)
    }

    func testAsyncOpenLoadsPosition() async throws {
        let (id, ed) = try notebook()
        ed.setViewPosition(pos)
        ed.close()
        let ed2 = try await NotebookEditor.open(id: id, library: lib)
        XCTAssertEqual(ed2.viewPosition, pos)
    }

    func testScrollingDoesNotDirtyNotebookNorTouchItsFile() throws {
        let (id, ed) = try notebook()
        let nbURL = lib.folder(for: id).appendingPathComponent("notebook.json")
        let before = try Data(contentsOf: nbURL)
        let modified = ed.notebook.modified
        ed.setViewPosition(pos)
        XCTAssertFalse(ed.isDirty)
        ed.close()
        XCTAssertEqual(ed.notebook.modified, modified)
        XCTAssertEqual(try Data(contentsOf: nbURL), before, "notebook.json không được ghi lại khi chỉ cuộn/phóng")
    }

    func testFlushAllWritesPendingPosition() throws {
        let (id, ed) = try notebook()
        ed.cameraSaveDelay = 60_000_000_000   // hẹn ghi rất xa: chỉ flushAll mới ghi được
        ed.setViewPosition(pos)
        XCTAssertNil(ViewPositionFile.read(from: lib.folder(for: id)), "chưa tới hạn ghi")
        XCTAssertTrue(ed.flushAll())
        XCTAssertEqual(ViewPositionFile.read(from: lib.folder(for: id)), pos)
    }

    func testContinuousScrollStillWritesLatestWithoutClose() async throws {
        let (id, ed) = try notebook()
        ed.cameraSaveDelay = 50_000_000
        var p = pos
        for i in 0..<20 {   // cuộn liên tục: hẹn ghi không bị dời mãi
            p.offsetInPage = CGFloat(i)
            ed.setViewPosition(p)
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNotNil(ViewPositionFile.read(from: lib.folder(for: id)), "đã ghi trong lúc còn cuộn")
        try await Task.sleep(nanoseconds: 300_000_000)
        ed.flushViewPosition(sync: true)
        XCTAssertEqual(ViewPositionFile.read(from: lib.folder(for: id))?.offsetInPage, 19)
    }

    func testCorruptOrInvalidFileIsIgnored() throws {
        let (id, _) = try notebook()
        let folder = lib.folder(for: id)
        let url = folder.appendingPathComponent("view.json")
        try Data("rác".utf8).write(to: url)
        XCTAssertNil(try NotebookEditor(id: id, library: lib).viewPosition)
        try Data(#"{"pageIndex":-2,"offsetInPage":5,"originX":0,"magnification":0}"#.utf8).write(to: url)
        XCTAssertNil(ViewPositionFile.read(from: folder), "thu phóng 0 → bỏ")
        try Data(#"{"pageIndex":-2,"offsetInPage":5,"originX":0,"magnification":2}"#.utf8).write(to: url)
        XCTAssertEqual(ViewPositionFile.read(from: folder)?.pageIndex, 0)
    }

    func testNonFinitePositionIsNotStored() throws {
        let (id, ed) = try notebook()
        ed.setViewPosition(NotebookViewPosition(pageIndex: 0, offsetInPage: .nan, originX: 0, magnification: 1))
        XCTAssertNil(ed.viewPosition)
        ed.close()
        XCTAssertNil(ViewPositionFile.read(from: lib.folder(for: id)))
    }

    func testWhiteboardIgnoresViewJson() throws {
        let id = try lib.createWhiteboard(title: "b")
        try ViewPositionFile.write(pos, to: lib.folder(for: id))
        XCTAssertNil(try NotebookEditor(id: id, library: lib).viewPosition)
    }

    func testPageIndexBeyondPagesClampsToLastPage() {
        let layout = PageLayout(sizes: [CGSize(width: 100, height: 200), CGSize(width: 100, height: 200)])
        let origin = pos.visibleOrigin(in: layout)   // pageIndex 3, sổ chỉ còn 2 trang
        XCTAssertEqual(origin.y, layout.frames[1].minY + pos.offsetInPage)
    }
}
