import XCTest
@testable import InkNoteCore

final class PageNumberInputTests: XCTestCase {
    func testTargetInRange() { XCTAssertEqual(PageNumberInput.target(from: "3", pageCount: 12), 2) }
    func testTargetClampsLowAndHigh() {
        XCTAssertEqual(PageNumberInput.target(from: "0", pageCount: 12), 0)
        XCTAssertEqual(PageNumberInput.target(from: "99", pageCount: 12), 11)
    }
    func testTargetEmptyIsNil() {
        XCTAssertNil(PageNumberInput.target(from: "", pageCount: 12))
        XCTAssertNil(PageNumberInput.target(from: "abc", pageCount: 12))
    }
    func testTargetZeroPagesIsNil() { XCTAssertNil(PageNumberInput.target(from: "1", pageCount: 0)) }
    func testLeadingZerosAndHugeNumbers() {
        XCTAssertEqual(PageNumberInput.target(from: "007", pageCount: 12), 6)
        XCTAssertEqual(PageNumberInput.target(from: "99999999999999999999", pageCount: 12), 11)
    }
    func testSanitizedKeepsDigitsAndCaps() {
        XCTAssertEqual(PageNumberInput.sanitized("12a"), "12")
        XCTAssertEqual(PageNumberInput.sanitized(" 5 "), "5")
        XCTAssertEqual(PageNumberInput.sanitized("1234567"), "12345")
    }
}
