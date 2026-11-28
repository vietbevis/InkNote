import AppKit
import XCTest
@testable import InkNoteCore

@MainActor
final class ScreenOverlayStoreTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() {
        for s in suites { UserDefaults().removePersistentDomain(forName: s) }
        suites = []
        super.tearDown()
    }

    private func pens() -> PenSettingsStore {
        let name = "inknote.test.\(UUID().uuidString)"
        suites.append(name)
        return PenSettingsStore(defaults: UserDefaults(suiteName: name)!)
    }

    private let a = ScreenDisplay(uuid: "A", frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
    private let b = ScreenDisplay(uuid: "B", frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080))

    private func open(_ root: URL, _ displays: [ScreenDisplay]) async throws -> (editor: NotebookEditor, pages: [String: UUID]) {
        try await NotebookEditor.openScreenOverlay(libraryRoot: root, displays: displays, penSettings: pens())
    }

    private func stroke() -> Stroke {
        Stroke(kind: .pen, color: RGBA(0, 0, 0, 1), width: 3,
               points: [InkPoint(x: 10, y: 10, pressure: 1), InkPoint(x: 50, y: 40, pressure: 1)])
    }

    private func page(_ e: NotebookEditor, _ id: UUID) -> Page { e.notebook.pages[e.pageIndex(id)!] }

    func testCreatesHiddenOverlayNotebook() async throws {
        let root = tempDir()
        let (editor, pages) = try await open(root, [a, b])
        XCTAssertTrue(FileManager.default.fileExists(atPath: ScreenOverlayStore.folder(libraryRoot: root).path))
        let lib = LibraryStore(root: root, moveToTrash: false)
        lib.reload()
        XCTAssertTrue(lib.notebooks.isEmpty)
        XCTAssertEqual(editor.notebook.pages.count, 2)
        XCTAssertEqual(pages.count, 2)
        XCTAssertTrue(editor.notebook.pages.allSatisfy { $0.paperColor.a == 0 })
        XCTAssertEqual(editor.notebook.title, ScreenOverlayStore.title)
        editor.close()
    }

    func testReopenKeepsStrokesPerDisplay() async throws {
        let root = tempDir()
        var (e, pages) = try await open(root, [a])
        let id = try XCTUnwrap(pages["A"])
        e.addStroke(stroke(), to: id)
        e.saveNow(sync: true)
        e.close()
        (e, pages) = try await open(root, [a])
        XCTAssertEqual(pages["A"], id)
        XCTAssertEqual(page(e, id).strokes.count, 1)
        e.close()
    }

    /// Thoát app dựa vào `flushAll()` của sổ ẩn để huỷ thoát khi ghi lỗi (nét chưa lưu không được mất lặng lẽ).
    func testOverlayFlushReportsFailedSave() async throws {
        let root = tempDir()
        let (e, pages) = try await open(root, [a])
        e.addStroke(stroke(), to: try XCTUnwrap(pages["A"]))
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: e.folder.path)
        addTeardownBlock { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: e.folder.path) }
        XCTAssertFalse(e.flushAll(), "ghi lỗi → flush báo thất bại")
        XCTAssertTrue(e.isDirty)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: e.folder.path)
        XCTAssertTrue(e.flushAll())
        e.close()
    }

    func testDisconnectedDisplayPageSurvives() async throws {
        let root = tempDir()
        var (e, pages) = try await open(root, [a, b])
        let bID = try XCTUnwrap(pages["B"])
        e.addStroke(stroke(), to: bID)
        e.saveNow(sync: true); e.close()
        (e, pages) = try await open(root, [a])
        XCTAssertNil(pages["B"])
        e.addStroke(stroke(), to: try XCTUnwrap(pages["A"]))
        e.saveNow(sync: true); e.close()
        (e, pages) = try await open(root, [a, b])
        XCTAssertEqual(pages["B"], bID)
        XCTAssertEqual(page(e, bID).strokes.count, 1)
        e.close()
    }

    func testApplyLayoutCreatesNoUndoStep() async throws {
        let root = tempDir()
        let (e, pages) = try await open(root, [a])
        let aID = try XCTUnwrap(pages["A"])
        e.addStroke(stroke(), to: aID)
        XCTAssertTrue(e.canUndo)
        let resized = ScreenDisplay(uuid: "A", frame: CGRect(x: 0, y: 0, width: 1000, height: 700))
        let c = ScreenDisplay(uuid: "C", frame: CGRect(x: 1000, y: 0, width: 800, height: 600))
        let connected = e.applyScreenLayout([resized, c])
        XCTAssertEqual(connected.count, 2)
        XCTAssertEqual(page(e, aID).size, CGSize(width: 1000, height: 700))
        let cID = try XCTUnwrap(connected["C"])
        e.undo()
        XCTAssertEqual(page(e, aID).strokes.count, 0)
        XCTAssertNotNil(e.pageIndex(cID))
        XCTAssertEqual(page(e, aID).size, CGSize(width: 1000, height: 700))
        XCTAssertFalse(e.canUndo)
        e.close()
    }

    func testUnreadableOverlayIsNotOverwritten() async throws {
        let root = tempDir()
        let folder = ScreenOverlayStore.folder(libraryRoot: root)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("notebook.json")
        let garbage = Data("not json {{".utf8)
        try garbage.write(to: file)
        do {
            _ = try await open(root, [a])
            XCTFail("should throw")
        } catch ScreenOverlayError.unreadable(let url) {
            XCTAssertEqual(url.lastPathComponent, "notebook.json")
        }
        XCTAssertEqual(try Data(contentsOf: file), garbage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(ScreenOverlayStore.mapFileName).path))
    }

    func testCorruptMapStillOpens() async throws {
        let root = tempDir()
        var (e, pages) = try await open(root, [a])
        let old = try XCTUnwrap(pages["A"])
        e.saveNow(sync: true); e.close()
        try Data("garbage".utf8).write(to: ScreenOverlayStore.folder(libraryRoot: root)
            .appendingPathComponent(ScreenOverlayStore.mapFileName))
        (e, pages) = try await open(root, [a])
        XCTAssertNotEqual(pages["A"], old)
        XCTAssertNotNil(e.pageIndex(old))
        XCTAssertEqual(e.notebook.pages.count, 2)
        e.close()
    }

    func testTransparentPageRendersNoPaper() {
        var p = ScreenOverlayLayout.transparentPage(size: CGSize(width: 100, height: 100))
        p.strokes.append(Stroke(kind: .pen, color: RGBA(0, 0, 0, 1), width: 6,
            points: [InkPoint(x: 10, y: 50, pressure: 1), InkPoint(x: 90, y: 50, pressure: 1)]))
        let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Gốc trên-trái như trang: lật trục y của bitmap.
        ctx.translateBy(x: 0, y: 100); ctx.scaleBy(x: 1, y: -1)
        PageRenderer.drawPage(p, in: ctx, assets: nil)
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { data[(y * 100 + x) * 4 + 3] }
        XCTAssertEqual(alpha(50, 10), 0)
        XCTAssertGreaterThan(alpha(50, 50), 0)
    }

    func testDocumentDropOnOverlayAddsImagesNotPagesOrUndo() async throws {
        let root = tempDir("lib")
        let (ed, pages) = try await open(root, [a])
        let pid = try XCTUnwrap(pages["A"])
        let url = tempDir().appendingPathComponent("doc.pdf")
        try Fixtures.pdf(pages: 2).write(to: url)
        XCTAssertFalse(ed.canUndo)
        ed.handleDrop([url], on: pid, at: CGPoint(x: 100, y: 100))
        for _ in 0..<200 where (ed.page(pid)?.elements.count ?? 0) < 2 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(ed.notebook.pages.count, 1, "overlay never gains pages from documents")
        XCTAssertEqual(ed.page(pid)?.elements.count, 2)
        ed.undo()
        XCTAssertEqual(ed.notebook.pages.count, 1)
        XCTAssertEqual(ed.page(pid)?.elements.count, 0, "undo removes only the images")
    }
}
