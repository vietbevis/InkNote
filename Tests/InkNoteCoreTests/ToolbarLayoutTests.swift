import XCTest
@testable import InkNoteCore

/// Bố cục thanh nổi phía trên: chỉ còn viên tuỳ chọn, một hàng.
final class ToolbarLayoutTests: XCTestCase {
    func testTopInsetIsOneCapsule() {
        // Lề trên 12 + viên 42 + khoảng thở 10: thanh trên chỉ còn viên tuỳ chọn, luôn một hàng.
        XCTAssertEqual(ToolbarLayout.topInset, 12 + ToolbarLayout.capsuleHeight + 10)
    }
}
