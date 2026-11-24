import XCTest
@testable import InkNoteCore

@MainActor
final class CameraFileTests: XCTestCase {
    private var lib: LibraryStore!

    override func setUp() async throws {
        lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
    }

    private func board() throws -> (UUID, NotebookEditor) {
        let id = try lib.createWhiteboard(title: "b")
        return (id, try NotebookEditor(id: id, library: lib))
    }

    func testCameraRoundTripsThroughCameraJson() throws {
        let (id, ed) = try board()
        ed.setBoardCamera(Camera(offset: CGPoint(x: 120, y: -40), zoom: 2.5))
        ed.close()
        XCTAssertTrue(FileManager.default.fileExists(atPath: lib.folder(for: id).appendingPathComponent("camera.json").path))
        let ed2 = try NotebookEditor(id: id, library: lib)
        XCTAssertEqual(ed2.boardCamera, Camera(offset: CGPoint(x: 120, y: -40), zoom: 2.5))
    }

    func testPanOnlyDoesNotDirtyNotebookNorTouchItsFile() throws {
        let (id, ed) = try board()
        let nbURL = lib.folder(for: id).appendingPathComponent("notebook.json")
        let before = try Data(contentsOf: nbURL)
        let modified = ed.notebook.modified
        ed.setBoardCamera(Camera(offset: CGPoint(x: 500, y: 500), zoom: 0.5))
        XCTAssertFalse(ed.isDirty)
        ed.close()
        XCTAssertEqual(ed.notebook.modified, modified)
        XCTAssertEqual(try Data(contentsOf: nbURL), before, "notebook.json không được ghi lại khi chỉ kéo/zoom")
        XCTAssertNotNil(CameraFile.read(from: lib.folder(for: id)))
    }

    func testDebouncedWriteHappensWithoutClose() async throws {
        let (id, ed) = try board()
        ed.cameraSaveDelay = 50_000_000
        ed.setBoardCamera(Camera(offset: CGPoint(x: 1, y: 2), zoom: 3))
        ed.setBoardCamera(Camera(offset: CGPoint(x: 3, y: 4), zoom: 3))
        let url = lib.folder(for: id).appendingPathComponent("camera.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "chưa tới hạn debounce")
        try await Task.sleep(nanoseconds: 400_000_000)
        ed.flushBoardCamera(sync: true)
        XCTAssertEqual(CameraFile.read(from: lib.folder(for: id))?.offset, CGPoint(x: 3, y: 4))
    }

    func testNonFiniteValuesAreSanitised() throws {
        let bad = Camera(offset: CGPoint(x: CGFloat.nan, y: CGFloat.infinity), zoom: CGFloat.nan)
        XCTAssertEqual(bad.sanitized, Camera(offset: .zero, zoom: 1))
        let (id, ed) = try board()
        ed.setBoardCamera(bad)
        ed.close()                                        // không được ném/ghi hỏng
        let read = try XCTUnwrap(CameraFile.read(from: lib.folder(for: id)))
        XCTAssertTrue(read.offset.x.isFinite && read.offset.y.isFinite && read.zoom.isFinite)
        // JSON hỏng/giá trị ngoài miền khi đọc
        let url = lib.folder(for: id).appendingPathComponent("camera.json")
        try Data(#"{"offset":[10,20],"zoom":9999}"#.utf8).write(to: url)
        XCTAssertEqual(CameraFile.read(from: lib.folder(for: id)), Camera(offset: CGPoint(x: 10, y: 20), zoom: Camera.maxZoom))
        try Data("rác".utf8).write(to: url)
        XCTAssertNil(CameraFile.read(from: lib.folder(for: id)))
    }

    func testLegacyBoardCameraFieldIsMigrated() throws {
        let id = try lib.createWhiteboard(title: "old")
        let folder = lib.folder(for: id)
        var nb = try NotebookIO.read(from: folder)
        nb.boardCamera = Camera(offset: CGPoint(x: 7, y: 9), zoom: 4)
        try NotebookIO.write(nb, to: folder, thumbnail: nil)
        let ed = try NotebookEditor(id: id, library: lib)
        XCTAssertEqual(ed.boardCamera, Camera(offset: CGPoint(x: 7, y: 9), zoom: 4))
        XCTAssertEqual(CameraFile.read(from: folder), ed.boardCamera, "đã chuyển sang camera.json")
        XCTAssertNil(ed.notebook.boardCamera)
    }
}
