import XCTest
@testable import InkNoteCore

@MainActor
final class RecentlyClosedStoreTests: XCTestCase {
    private func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    private func closed(_ n: Int, _ title: String? = nil, kind: NotebookKind = .notebook) -> ClosedTab {
        ClosedTab(notebook: id(n), title: title ?? "Sổ \(n)", kind: kind,
                  closedAt: Date(timeIntervalSinceReferenceDate: 1000 + TimeInterval(n)))
    }

    private func store(_ storage: RecentlyClosedStorage = MemoryRecentlyClosedStorage()) -> RecentlyClosedStore {
        RecentlyClosedStore(storage: storage)
    }

    func testRemoveNotebooksDropsThoseAndSavesOnce() {
        let storage = MemoryRecentlyClosedStorage()
        let s = store(storage)
        for n in 1...3 { s.record(closed(n)) }
        s.remove(notebooks: [id(1), id(3)])
        XCTAssertEqual(s.items.map(\.notebook), [id(2)])
        XCTAssertEqual(store(storage).items.map(\.notebook), [id(2)])
        let saved = storage.data
        s.remove(notebooks: [UUID()])
        XCTAssertEqual(storage.data, saved)
    }

    func testRecordPutsMostRecentFirst() {
        let s = store()
        for n in 1...3 { s.record(closed(n)) }
        XCTAssertEqual(s.items.map(\.notebook), [id(3), id(2), id(1)])
    }

    func testRecordSameNotebookMovesToFrontWithoutDuplicate() {
        let s = store()
        s.record(closed(1, "A"))
        s.record(closed(2, "B"))
        s.record(closed(1, "A2"))
        XCTAssertEqual(s.items.map(\.notebook), [id(1), id(2)])
        XCTAssertEqual(s.items[0].title, "A2")
    }

    func testKeepsOnlyTenMostRecent() {
        let s = store()
        for n in 1...12 { s.record(closed(n)) }
        XCTAssertEqual(s.items.count, 10)
        XCTAssertEqual(s.items.first?.notebook, id(12))
        XCTAssertEqual(s.items.last?.notebook, id(3))
    }

    func testRemoveDropsOnlyThatNotebook() {
        let s = store()
        for n in 1...3 { s.record(closed(n)) }
        s.remove(notebook: id(2))
        XCTAssertEqual(s.items.map(\.notebook), [id(3), id(1)])
        s.remove(notebook: id(9))
        XCTAssertEqual(s.items.map(\.notebook), [id(3), id(1)])
    }

    func testReloadsWhatWasSaved() {
        let storage = MemoryRecentlyClosedStorage()
        let store1 = store(storage)
        store1.record(closed(1, kind: .whiteboard))
        store1.record(closed(2))
        XCTAssertEqual(RecentlyClosedStore(storage: storage).items, store1.items)
    }

    func testUnreadableDataStartsEmpty() {
        XCTAssertEqual(store(MemoryRecentlyClosedStorage(data: Data("nope".utf8))).items, [])
    }

    func testFileStorageRoundTrip() {
        let url = tempDir("closed").appendingPathComponent("recently-closed.json")
        XCTAssertNil(FileRecentlyClosedStorage(url: url).load())
        let first = store(FileRecentlyClosedStorage(url: url))
        first.record(closed(1))
        XCTAssertEqual(store(FileRecentlyClosedStorage(url: url)).items, first.items)
    }

    func testRemoveAllClearsAndSaves() {
        let storage = MemoryRecentlyClosedStorage()
        let s = store(storage)
        s.record(closed(1))
        s.removeAll()
        XCTAssertEqual(s.items, [])
        XCTAssertEqual(store(storage).items, [])
    }
}
