import XCTest
@testable import InkNoteCore

final class LibraryFilterTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let day: TimeInterval = 24 * 3600

    private func meta(_ title: String, daysAgo: Double, kind: NotebookKind = .notebook) -> NotebookMeta {
        NotebookMeta(id: UUID(), title: title, modified: now.addingTimeInterval(-daysAgo * day), pageCount: 1, kind: kind)
    }

    private lazy var sample: [NotebookMeta] = [
        meta("Giải tích 2", daysAgo: 1),
        meta("Đại số tuyến tính", daysAgo: 10),
        meta("Sơ đồ dự án", daysAgo: 3, kind: .whiteboard),
        meta("Brainstorm", daysAgo: 30, kind: .whiteboard),
        meta("Hoá học", daysAgo: 6.9),
    ]

    func testSectionFiltering() {
        let all = LibraryFilter.filter(sample, section: .all, query: "", sort: .modified, now: now)
        XCTAssertEqual(all.count, 5)
        let notebooks = LibraryFilter.filter(sample, section: .notebooks, query: "", sort: .modified, now: now)
        XCTAssertEqual(Set(notebooks.map(\.title)), ["Giải tích 2", "Đại số tuyến tính", "Hoá học"])
        let boards = LibraryFilter.filter(sample, section: .whiteboards, query: "", sort: .modified, now: now)
        XCTAssertEqual(Set(boards.map(\.title)), ["Sơ đồ dự án", "Brainstorm"])
    }

    func testRecentMeansModifiedWithinSevenDays() {
        let recent = LibraryFilter.filter(sample, section: .recent, query: "", sort: .modified, now: now)
        XCTAssertEqual(recent.map(\.title), ["Giải tích 2", "Sơ đồ dự án", "Hoá học"])
        let edge = [meta("Đúng 7 ngày", daysAgo: 7), meta("Hơn 7 ngày", daysAgo: 7.01)]
        XCTAssertEqual(LibraryFilter.filter(edge, section: .recent, query: "", sort: .modified, now: now).map(\.title),
                       ["Đúng 7 ngày"])
    }

    func testVietnameseDiacriticInsensitiveSearch() {
        func titles(_ q: String) -> [String] {
            LibraryFilter.filter(sample, section: .all, query: q, sort: .title, now: now).map(\.title)
        }
        XCTAssertEqual(titles("giai tich"), ["Giải tích 2"])
        XCTAssertEqual(titles("GIẢI"), ["Giải tích 2"])
        XCTAssertEqual(titles("dai so"), ["Đại số tuyến tính"])     // đ ↔ d
        XCTAssertEqual(titles("  tuyen   dai "), ["Đại số tuyến tính"])  // mọi từ, không theo thứ tự
        XCTAssertEqual(titles("hoa"), ["Hoá học"])
        XCTAssertEqual(titles("xyz"), [])
        XCTAssertEqual(titles("   ").count, 5)
    }

    func testSortByTitleUsesVietnameseCollationAndNumbers() {
        let metas = ["Hoá học", "Đại số", "Bài tập", "Dữ liệu", "Cơ học", "Chương 10", "Chương 2"].enumerated()
            .map { meta($0.element, daysAgo: Double($0.offset)) }
        let sorted = LibraryFilter.filter(metas, section: .all, query: "", sort: .title, now: now).map(\.title)
        XCTAssertEqual(sorted, ["Bài tập", "Chương 2", "Chương 10", "Cơ học", "Dữ liệu", "Đại số", "Hoá học"])
    }

    func testSortByModifiedNewestFirst() {
        let sorted = LibraryFilter.filter(sample, section: .all, query: "", sort: .modified, now: now).map(\.title)
        XCTAssertEqual(sorted, ["Giải tích 2", "Sơ đồ dự án", "Hoá học", "Đại số tuyến tính", "Brainstorm"])
    }

    func testCounts() {
        let c = LibraryFilter.counts(sample, now: now)
        XCTAssertEqual(c[.all], 5)
        XCTAssertEqual(c[.notebooks], 3)
        XCTAssertEqual(c[.whiteboards], 2)
        XCTAssertEqual(c[.recent], 3)
        XCTAssertEqual(c[.trash], 0)
        let withTrash = LibraryFilter.counts(sample, trashCount: 2, now: now)
        XCTAssertEqual(withTrash[.trash], 2)
        XCTAssertEqual(withTrash[.all], 5)
    }

    func testTrashSectionListsNoLiveNotebooks() {
        XCTAssertTrue(LibraryFilter.filter(sample, section: .trash, query: "", sort: .modified, now: now).isEmpty)
    }

    func testFilterTrashSearchesAndOrdersByDeletion() {
        func item(_ t: String, _ d: Double) -> TrashedNotebook {
            TrashedNotebook(meta: meta(t, daysAgo: 20), deletedAt: now.addingTimeInterval(-d * day))
        }
        let items = [item("Hoá học", 2), item("Đại số tuyến tính", 3), item("Giải tích 2", 1)]
        XCTAssertEqual(LibraryFilter.filterTrash(items, query: "").map(\.meta.title),
                       ["Giải tích 2", "Hoá học", "Đại số tuyến tính"])
        XCTAssertEqual(LibraryFilter.filterTrash(items, query: "dai so").map(\.meta.title), ["Đại số tuyến tính"])
        XCTAssertTrue(LibraryFilter.filterTrash(items, query: "xyz").isEmpty)
    }

    func testSortByTitleTieBreaksOnModifiedThenId() {
        let a = meta("Ghi chú", daysAgo: 5)
        let b = meta("ghi chú", daysAgo: 1)     // cùng tên (không phân biệt hoa/thường) → mới sửa trước
        let id1 = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let id2 = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let c = NotebookMeta(id: id2, title: "Ghi chú", modified: now.addingTimeInterval(-9 * day), pageCount: 1, kind: .notebook)
        let d = NotebookMeta(id: id1, title: "Ghi chú", modified: now.addingTimeInterval(-9 * day), pageCount: 1, kind: .notebook)
        let sorted = LibraryFilter.filter([a, c, b, d], section: .all, query: "", sort: .title, now: now)
        XCTAssertEqual(sorted.map(\.id), [b.id, a.id, id1, id2])
    }

    func testIndexMatchesStaticFunctionsAndPrecomputesTitles() {
        let index = LibraryIndex(sample)
        for q in ["", "dai so", "GIAI", "xyz"] {
            for sort in LibrarySort.allCases {
                for sec in LibrarySection.allCases {
                    XCTAssertEqual(index.filter(section: sec, query: q, sort: sort, now: now).map(\.id),
                                   LibraryFilter.filter(sample, section: sec, query: q, sort: sort, now: now).map(\.id))
                }
            }
        }
        XCTAssertEqual(index.counts(now: now), LibraryFilter.counts(sample, now: now))
        XCTAssertEqual(index.counts(trashCount: 4, now: now), LibraryFilter.counts(sample, trashCount: 4, now: now))
        XCTAssertEqual(index.normalizedTitle(of: sample[1].id), "dai so tuyen tinh")
    }

    func testRecentIncludesFutureDates() {
        // Sửa trong "tương lai" (đồng hồ lệch) vẫn tính là gần đây.
        let future = [meta("Tương lai", daysAgo: -2)]
        XCTAssertEqual(LibraryFilter.filter(future, section: .recent, query: "", sort: .modified, now: now).count, 1)
    }

    func testCapitalDInQuery() {
        XCTAssertEqual(LibraryFilter.filter(sample, section: .all, query: "ĐẠI", sort: .title, now: now).map(\.title),
                       ["Đại số tuyến tính"])
    }
}
