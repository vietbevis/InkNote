import XCTest
@testable import InkNoteCore

final class TabSearchTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 10_000)
    private let w1 = UUID(), w2 = UUID()
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    private var items: [TabSearch.OpenItem] {
        [
            TabSearch.OpenItem(id: a, window: w1, title: "Ghi chép viết tay", kind: .notebook, lastViewed: now - 100),
            TabSearch.OpenItem(id: b, window: w1, title: "Thư viện", kind: nil, lastViewed: now - 10),
            TabSearch.OpenItem(id: c, window: w2, title: "Bảng trắng 50k nét", kind: .whiteboard, lastViewed: now - 10),
            TabSearch.OpenItem(id: d, window: w2, title: "Giáo trình mẫu (300 trang)", kind: .notebook,
                               lastViewed: now - 500),
        ]
    }

    private func ids(_ query: String) -> [UUID] { TabSearch.open(items, query: query).map(\.id) }

    func testBlankQueryListsAllMostRecentFirst() {
        XCTAssertEqual(ids(""), [b, c, a, d])
        XCTAssertEqual(ids("   "), [b, c, a, d])
    }

    func testQueryIgnoresCaseAndDiacritics() {
        XCTAssertEqual(ids("GHI CHEP"), [a])
        XCTAssertEqual(ids("bang trang"), [c])
        XCTAssertEqual(ids("tay ghi"), [a])
        XCTAssertEqual(ids("THƯ VIỆN"), [b])
    }

    func testQueryWithNoMatchIsEmpty() {
        XCTAssertEqual(ids("xyz"), [])
    }

    func testOpenListSpansWindows() {
        XCTAssertEqual(Set(TabSearch.open(items, query: "").map(\.window)), [w1, w2])
    }

    func testClosedFilterKeepsStoreOrder() {
        let k1 = ClosedTab(notebook: UUID(), title: "Ghi chép viết tay", kind: .notebook, closedAt: now)
        let k2 = ClosedTab(notebook: UUID(), title: "Giáo trình mẫu (300 trang)", kind: .notebook, closedAt: now - 5)
        let k3 = ClosedTab(notebook: UUID(), title: "Ghi nhớ", kind: .whiteboard, closedAt: now - 9)
        XCTAssertEqual(TabSearch.closed([k1, k2, k3], query: "ghi"), [k1, k3])
        XCTAssertEqual(TabSearch.closed([k1, k2, k3], query: ""), [k1, k2, k3])
    }

    func testMovedHighlight() {
        XCTAssertEqual(TabSearch.movedHighlight(nil, by: 1, count: 3), 0)
        XCTAssertEqual(TabSearch.movedHighlight(nil, by: -1, count: 3), 2)
        XCTAssertEqual(TabSearch.movedHighlight(0, by: -1, count: 3), 0)
        XCTAssertEqual(TabSearch.movedHighlight(1, by: 1, count: 3), 2)
        XCTAssertEqual(TabSearch.movedHighlight(2, by: 1, count: 3), 2)
        XCTAssertEqual(TabSearch.movedHighlight(5, by: -1, count: 3), 2)
        XCTAssertNil(TabSearch.movedHighlight(0, by: 1, count: 0))
    }

    func testLastViewedLabel() {
        func label(_ ago: TimeInterval) -> String { TabSearch.lastViewedLabel(now - ago, now: now) }
        XCTAssertEqual(label(0), "vừa xem")
        XCTAssertEqual(label(59), "vừa xem")
        XCTAssertEqual(label(-30), "vừa xem")
        XCTAssertEqual(label(60), "1 phút")
        XCTAssertEqual(label(310), "5 phút")
        XCTAssertEqual(label(3599), "59 phút")
        XCTAssertEqual(label(3600), "1 giờ")
        XCTAssertEqual(label(86399), "23 giờ")
        XCTAssertEqual(label(86400), "1 ngày")
        XCTAssertEqual(label(259200), "3 ngày")
    }

    func testClosedLabel() {
        func label(_ ago: TimeInterval) -> String { TabSearch.closedLabel(now - ago, now: now) }
        XCTAssertEqual(label(0), "vừa đóng")
        XCTAssertEqual(label(59), "vừa đóng")
        XCTAssertEqual(label(-30), "vừa đóng")
        XCTAssertEqual(label(60), "đóng 1 phút trước")
        XCTAssertEqual(label(310), "đóng 5 phút trước")
        XCTAssertEqual(label(3599), "đóng 59 phút trước")
        XCTAssertEqual(label(3600), "đóng 1 giờ trước")
        XCTAssertEqual(label(86399), "đóng 23 giờ trước")
        XCTAssertEqual(label(86400), "đóng 1 ngày trước")
        XCTAssertEqual(label(259200), "đóng 3 ngày trước")
    }
}
