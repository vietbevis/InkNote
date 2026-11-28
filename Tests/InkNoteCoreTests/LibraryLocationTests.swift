import XCTest
@testable import InkNoteCore

@MainActor
final class LibraryLocationTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("loc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    private func dir(_ name: String) throws -> URL {
        let u = tmp.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private func makeLibrary(_ name: String) throws -> URL {
        let u = try dir(name)
        let nb = try dir("\(name)/\(UUID().uuidString)")
        try Data("{}".utf8).write(to: nb.appendingPathComponent("notebook.json"))
        return u
    }
    private func same(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path
    }
    private func resolve(env: [String: String] = [:], stored: String? = nil) -> LibraryLocation.Resolution {
        LibraryLocation.resolve(environment: env, storedPath: stored, currentDirectory: "/",
                                applicationSupport: tmp.appendingPathComponent("appsupport"))
    }

    func testEnvironmentWinsOverStored() throws {
        let a = try dir("A"), b = try dir("B")
        let r = resolve(env: [LibraryStore.libraryRootVariable: a.path], stored: b.path)
        XCTAssertEqual(r, .environment(a.standardizedFileURL))
    }
    func testStoredWinsOverDefault() throws {
        let b = try dir("B")
        XCTAssertEqual(resolve(stored: b.path), .stored(b.standardizedFileURL))
    }
    func testDefaultWhenNothingStored() {
        XCTAssertEqual(resolve(), .applicationSupport(tmp.appendingPathComponent("appsupport")))
    }
    func testMissingStoredIsReportedNotCreated() {
        let gone = tmp.appendingPathComponent("gone/lib", isDirectory: true)
        XCTAssertEqual(resolve(stored: gone.path), .storedMissing(gone.standardizedFileURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("gone").path))
    }

    func testClassifyCurrent() throws {
        let c = try dir("cur")
        XCTAssertEqual(LibraryLocation.classify(c, currentRoot: c), .current)
        XCTAssertEqual(LibraryLocation.classify(try dir("cur/sub"), currentRoot: c), .insideCurrent)
    }
    func testClassifyLibraryByNotebookFolder() throws {
        XCTAssertEqual(LibraryLocation.classify(try makeLibrary("lib"), currentRoot: nil), .library)
    }
    func testClassifyLibraryByTrashOrOverlay() throws {
        let t = try dir("t"); _ = try dir("t/.trash")
        let o = try dir("o"); _ = try dir("o/.screen-overlay")
        XCTAssertEqual(LibraryLocation.classify(t, currentRoot: nil), .library)
        XCTAssertEqual(LibraryLocation.classify(o, currentRoot: nil), .library)
    }
    func testClassifyEmptyIgnoresDSStore() throws {
        let e = try dir("e")
        try Data().write(to: e.appendingPathComponent(".DS_Store"))
        XCTAssertEqual(LibraryLocation.classify(e, currentRoot: nil), .empty)
        XCTAssertEqual(LibraryLocation.classify(tmp.appendingPathComponent("missing"), currentRoot: nil), .empty)
    }
    func testUUIDFolderWithoutNotebookIsOther() throws {
        let f = try dir("f"); _ = try dir("f/\(UUID().uuidString)")
        XCTAssertEqual(LibraryLocation.classify(f, currentRoot: nil), .other)
    }

    func testChoosingEmptyFolderMoves() throws {
        let cur = try makeLibrary("cur"), f = try dir("F")
        XCTAssertEqual(LibraryLocation.change(choosing: f, currentRoot: cur), .moveTo(f))
    }
    func testChoosingOtherFolderMovesIntoInkNoteSubfolder() throws {
        let cur = try makeLibrary("cur"), f = try dir("F")
        try Data("x".utf8).write(to: f.appendingPathComponent("a.txt"))
        XCTAssertEqual(LibraryLocation.change(choosing: f, currentRoot: cur), .moveTo(f.appendingPathComponent("InkNote", isDirectory: true)))
    }
    func testChoosingLibrarySwitches() throws {
        let cur = try makeLibrary("cur"), lib = try makeLibrary("lib")
        XCTAssertEqual(LibraryLocation.change(choosing: lib, currentRoot: cur), .switchTo(lib))
    }
    func testChoosingCurrentIsNoOp() throws {
        let cur = try makeLibrary("cur")
        XCTAssertEqual(LibraryLocation.change(choosing: cur, currentRoot: cur), .none)
    }
    func testChoosingFolderInsideCurrentIsRefused() throws {
        let cur = try makeLibrary("cur"), inner = try dir("cur/inner")
        XCTAssertEqual(LibraryLocation.change(choosing: inner, currentRoot: cur),
                       .refuse("Không thể chuyển thư viện vào bên trong chính nó."))
    }
    func testParentWhoseInkNoteIsCurrentIsNoOp() throws {
        let p = try dir("P"), cur = try makeLibrary("P/InkNote")
        XCTAssertEqual(LibraryLocation.change(choosing: p, currentRoot: cur), .none)
    }
    func testOtherWithForeignInkNoteSubfolderIsRefused() throws {
        let cur = try makeLibrary("cur"), f = try dir("F")
        try Data("x".utf8).write(to: f.appendingPathComponent("a.txt"))
        let sub = try dir("F/InkNote")
        try Data("x".utf8).write(to: sub.appendingPathComponent("b.txt"))
        XCTAssertEqual(LibraryLocation.change(choosing: f, currentRoot: cur),
                       .refuse("Thư mục “InkNote” trong “F” đã có dữ liệu khác, không phải thư viện InkNote."))
    }
    func testChoosingWhenCurrentMissingSwitches() throws {
        let f = try dir("F")
        XCTAssertEqual(LibraryLocation.change(choosing: f, currentRoot: nil), .switchTo(f))
    }
    func testDefaultMovesBackWhenEmpty() throws {
        let cur = try makeLibrary("cur"), d = tmp.appendingPathComponent("def")
        XCTAssertEqual(LibraryLocation.change(toDefault: d, currentRoot: cur), .moveTo(d))
        let other = try dir("other"); try Data("x".utf8).write(to: other.appendingPathComponent("a"))
        XCTAssertEqual(LibraryLocation.change(toDefault: other, currentRoot: cur),
                       .refuse("Thư mục mặc định đã có dữ liệu khác, không phải thư viện InkNote."))
    }
    func testDefaultSwitchesWhenLibrary() throws {
        let cur = try makeLibrary("cur"), lib = try makeLibrary("lib")
        XCTAssertEqual(LibraryLocation.change(toDefault: lib, currentRoot: cur), .switchTo(lib))
    }

    func testLibraryStoreRelocateReloads() throws {
        let a = try dir("A"), b = tmp.appendingPathComponent("B", isDirectory: true)
        let store = LibraryStore(root: a, moveToTrash: false)
        let id = try store.createNotebook(title: "x", style: .blank, size: .a4Portrait, paperColor: .white)
        try FileManager.default.copyItem(at: a, to: b)
        store.relocate(to: b)
        XCTAssertEqual(store.root, b)
        XCTAssertEqual(store.notebooks.map(\.id), [id])
        XCTAssertTrue(store.trashRoot.path.hasPrefix(b.path))
        let c = tmp.appendingPathComponent("C")
        store.relocate(to: c)
        XCTAssertTrue(store.notebooks.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: c.path))
    }
    func testRecentlyClosedRelocateLoadsNewItems() {
        let s1 = MemoryRecentlyClosedStorage(), s2 = MemoryRecentlyClosedStorage()
        let store = RecentlyClosedStore(storage: s1)
        store.record(ClosedTab(notebook: UUID(), title: "A", kind: .notebook, closedAt: Date()))
        let other = RecentlyClosedStore(storage: s2)
        let t = ClosedTab(notebook: UUID(), title: "B", kind: .notebook, closedAt: Date())
        other.record(t)
        store.relocate(to: s2)
        XCTAssertEqual(store.items.map(\.title), ["B"])
        store.removeAll()
        XCTAssertEqual(RecentlyClosedStore(storage: s2).items, [])
    }
}
