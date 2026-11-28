import XCTest
@testable import InkNoteCore

@MainActor
final class LibraryMoverTests: XCTestCase {
    private var tmp: URL!
    private var source: URL!

    override func setUp() async throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mov-\(UUID().uuidString)", isDirectory: true)
        source = tmp.appendingPathComponent("src", isDirectory: true)
        let store = LibraryStore(root: source, moveToTrash: false)
        _ = try store.createNotebook(title: "A", style: .blank, size: .a4Portrait, paperColor: .white)
        let b = try store.createNotebook(title: "B", style: .blank, size: .a4Portrait, paperColor: .white)
        XCTAssertTrue(store.delete(b))
        let overlay = source.appendingPathComponent(".screen-overlay", isDirectory: true)
        try FileManager.default.createDirectory(at: overlay, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: overlay.appendingPathComponent("displays.json"))
        try Data("[]".utf8).write(to: source.appendingPathComponent("recently-closed.json"))
        try Data("ds".utf8).write(to: source.appendingPathComponent(".DS_Store"))
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: tmp) }

    private func tree(_ root: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return out }
        let base = root.resolvingSymlinksInPath().path
        for case let u as URL in e {
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            out[String(u.resolvingSymlinksInPath().path.dropFirst(base.count + 1))] = try? Data(contentsOf: u)
        }
        return out
    }
    private var dest: URL { tmp.appendingPathComponent("dest", isDirectory: true) }
    private func exists(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }

    func testMoveCopiesEverythingThenRemovesOriginals() throws {
        var expected = tree(source); expected[".DS_Store"] = nil
        XCTAssertGreaterThan(expected.count, 5)
        let result = try LibraryMover().move(from: source, to: dest)
        XCTAssertEqual(result.leftovers, [])
        XCTAssertEqual(tree(dest), expected)
        XCTAssertEqual(Set(tree(source).keys), [".DS_Store"])
        XCTAssertTrue(exists(source))
    }

    private final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ e: String) { lock.lock(); items.append(e); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }

    func testCommitRunsAfterCopyAndBeforeRemoval() throws {
        let events = Events()
        let src = source!, dst = dest
        let names = try FileManager.default.contentsOfDirectory(atPath: src.path).filter { $0 != ".DS_Store" }
        _ = try LibraryMover().move(from: src, to: dst, commit: {
            let left = (try? FileManager.default.contentsOfDirectory(atPath: src.path).filter { $0 != ".DS_Store" }) ?? []
            let copied = (try? FileManager.default.contentsOfDirectory(atPath: dst.path)) ?? []
            events.add("commit originals=\(left.count) copies=\(copied.count)")
        })
        XCTAssertEqual(events.all, ["commit originals=\(names.count) copies=\(names.count)"])
        XCTAssertFalse(exists(source.appendingPathComponent("recently-closed.json")))
    }

    func testCommitFailureRollsBackAndKeepsOriginals() throws {
        struct Boom: Error {}
        let before = tree(source)
        XCTAssertThrowsError(try LibraryMover().move(from: source, to: dest, commit: { throw Boom() }))
        XCTAssertEqual(tree(source), before)
        XCTAssertFalse(exists(dest))
    }

    func testCommitDoesNotRunWhenCopyFails() throws {
        let events = Events()
        let mover = LibraryMover(copy: { _, _ in throw CocoaError(.fileWriteUnknown) })
        XCTAssertThrowsError(try mover.move(from: source, to: dest, commit: { events.add("commit") }))
        XCTAssertEqual(events.all, [])
    }

    func testInjectedCopyFailureRollsBack() throws {
        let before = tree(source)
        struct Boom: Error {}
        let n = CopyCounter()
        let mover = LibraryMover(copy: { a, b in
            if n.next() == 2 { throw Boom() }
            try FileManager.default.copyItem(at: a, to: b)
        })
        XCTAssertThrowsError(try mover.move(from: source, to: dest)) {
            guard case .copyFailed = $0 as? LibraryMoveError else { return XCTFail("\($0)") }
        }
        XCTAssertFalse(exists(dest))
        XCTAssertEqual(tree(source), before)
    }

    func testRollbackLeavesPreexistingDestinationEmpty() throws {
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        struct Boom: Error {}
        let n = CopyCounter()
        let mover = LibraryMover(copy: { a, b in
            if n.next() == 2 { throw Boom() }
            try FileManager.default.copyItem(at: a, to: b)
        })
        XCTAssertThrowsError(try mover.move(from: source, to: dest))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dest.path), [])
    }

    func testVerificationMismatchRollsBack() throws {
        let before = tree(source)
        let mover = LibraryMover(copy: { a, b in
            try FileManager.default.copyItem(at: a, to: b)
            if let e = FileManager.default.enumerator(at: b, includingPropertiesForKeys: [.isRegularFileKey]) {
                for case let u as URL in e where (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                    try Data().write(to: u); return
                }
            }
            if (try? b.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { try Data().write(to: b) }
        })
        XCTAssertThrowsError(try mover.move(from: source, to: dest)) {
            guard case .verificationFailed = $0 as? LibraryMoveError else { return XCTFail("\($0)") }
        }
        XCTAssertFalse(exists(dest))
        XCTAssertEqual(tree(source), before)
    }

    func testNonEmptyDestinationFailsWithoutTouchingAnything() throws {
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dest.appendingPathComponent("x.txt"))
        let (s, d) = (tree(source), tree(dest))
        XCTAssertThrowsError(try LibraryMover().move(from: source, to: dest)) {
            XCTAssertEqual($0 as? LibraryMoveError, .destinationNotEmpty(dest.path))
        }
        XCTAssertEqual(tree(source), s)
        XCTAssertEqual(tree(dest), d)
    }

    func testDSStoreInDestinationDoesNotBlockMove() throws {
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dest.appendingPathComponent(".DS_Store"))
        XCTAssertNoThrow(try LibraryMover().move(from: source, to: dest))
        XCTAssertNotNil(tree(dest)["recently-closed.json"])
    }

    func testProgressEndsAtOne() throws {
        let log = LockedLog()
        _ = try LibraryMover().move(from: source, to: dest, progress: { log.add($0) })
        let v = log.values
        XCTAssertEqual(v.last, 1)
        XCTAssertEqual(v, v.sorted())
    }
}

private final class CopyCounter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
}
private final class LockedLog: @unchecked Sendable {
    private let lock = NSLock(); private var v: [Double] = []
    func add(_ x: Double) { lock.lock(); v.append(x); lock.unlock() }
    var values: [Double] { lock.lock(); defer { lock.unlock() }; return v }
}
