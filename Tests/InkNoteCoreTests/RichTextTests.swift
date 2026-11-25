import XCTest
@testable import InkNoteCore

final class RichTextTests: XCTestCase {
    private func base(_ s: String, size: CGFloat = 16, bold: Bool = false) -> TextContent {
        TextContent(string: s, fontSize: size, color: .ink, bold: bold)
    }
    private func ns(_ s: String) -> Int { (s as NSString).length }

    func testLegacyJSONDecodesWithoutRuns() throws {
        let json = #"{"string":"Xin chào","fontSize":18,"color":{"r":0.1,"g":0.1,"b":0.1,"a":1},"bold":true}"#
        let tc = try JSONDecoder().decode(TextContent.self, from: Data(json.utf8))
        XCTAssertNil(tc.runs)
        XCTAssertNil(tc.fill)
        XCTAssertEqual(tc.align, .left)
        XCTAssertEqual(tc.effectiveRuns(), [TextRun(length: 8, style: tc.baseStyle)])
        XCTAssertTrue(tc.baseStyle.bold)
        let out = try JSONSerialization.jsonObject(with: JSONEncoder().encode(tc)) as! [String: Any]
        XCTAssertNotNil(out["fontSize"]); XCTAssertEqual(out["bold"] as? Bool, true)
        XCTAssertNotNil(out["string"]); XCTAssertNotNil(out["color"])
    }

    func testApplyBoldToMiddleSplitsRuns() {
        let r = base("ABCDEF").applying(.bold, to: NSRange(location: 2, length: 2))
        XCTAssertEqual(r.effectiveRuns().map(\.length), [2, 2, 2])
        XCTAssertEqual(r.effectiveRuns().map(\.style.bold), [false, true, false])
    }

    func testToggleBoldOffWhenAllBold() {
        let o = base("ABCDEF")
        let r = o.applying(.bold, to: NSRange(location: 2, length: 2)).applying(.bold, to: NSRange(location: 2, length: 2))
        XCTAssertEqual(r, o.normalized())
    }

    func testNormalizedMergesAndFixesLength() {
        let s = base("ABCDEF").baseStyle
        var b = s; b.bold = true
        var tc = base("ABCDEF")
        tc.runs = [TextRun(length: 2, style: s), TextRun(length: 0, style: b), TextRun(length: 1, style: s), TextRun(length: 1, style: b)]
        var n = tc.normalized()
        XCTAssertEqual(n.effectiveRuns(), [TextRun(length: 3, style: s), TextRun(length: 3, style: b)])  // extended last
        tc.runs = [TextRun(length: 4, style: s), TextRun(length: 9, style: b)]
        n = tc.normalized()
        XCTAssertEqual(n.effectiveRuns(), [TextRun(length: 4, style: s), TextRun(length: 2, style: b)])  // trimmed
    }

    func testWholeBoxChangeUpdatesBaseAndRuns() {
        let r = base("ABCDEF").applying(.bold, to: NSRange(location: 1, length: 2)).applying(.fontSize(24), to: nil)
        XCTAssertEqual(r.baseStyle.fontSize, 24)
        XCTAssertEqual(r.fontSize, 24)
        XCTAssertTrue(r.effectiveRuns().allSatisfy { $0.style.fontSize == 24 })
        XCTAssertEqual(r.effectiveRuns().count, 3)
    }

    func testFontSizeStep() {
        XCTAssertEqual(base("a").applying(.fontSizeStep(1), to: nil).fontSize, 18)
        XCTAssertEqual(base("a").applying(.fontSizeStep(-1), to: nil).fontSize, 14)
        XCTAssertEqual(base("a", size: 64).applying(.fontSizeStep(1), to: nil).fontSize, 64)
    }

    func testFillAndAlignAreBoxLevel() {
        let o = base("ABCDEF")
        let red = RGBA(1, 0, 0)
        let f = o.applying(.fill(red), to: NSRange(location: 1, length: 2))
        XCTAssertEqual(f.fill, red); XCTAssertEqual(f.runs, o.runs); XCTAssertEqual(f.baseStyle, o.baseStyle)
        let a = o.applying(.align(.center), to: NSRange(location: 1, length: 2))
        XCTAssertEqual(a.align, .center); XCTAssertEqual(a.runs, o.runs); XCTAssertNil(a.fill)
    }

    func testStylesInRangeReportsMixed() {
        var tc = base("ABCDEF").applying(.fontSize(24), to: NSRange(location: 3, length: 3))
        tc = tc.applying(.bold, to: NSRange(location: 0, length: 4))
        let m = tc.styles(in: NSRange(location: 2, length: 3))
        XCTAssertNil(m.fontSize)
        XCTAssertFalse(m.bold)
        XCTAssertEqual(tc.styles(in: NSRange(location: 0, length: 3)).fontSize, 16)
        XCTAssertTrue(tc.styles(in: NSRange(location: 0, length: 3)).bold)
        XCTAssertEqual(tc.styles(in: nil).fontSize, nil)
    }

    func testCombiningMarksAndEmojiLengths() {
        let s = "Tie\u{0302}\u{0301}ng Vie\u{0323}\u{0302}t 👍🏽"
        let tc = base(s)
        let r = (s as NSString).range(of: "👍🏽")
        XCTAssertEqual(r.length, 4)
        let out = tc.applying(.color(RGBA(1, 0, 0)), to: r)
        XCTAssertEqual(out.string, s)
        XCTAssertEqual(out.effectiveRuns().map(\.length).reduce(0, +), ns(s))
        XCTAssertEqual(out.effectiveRuns().last?.length, 4)
        XCTAssertEqual(out.effectiveRuns().last?.style.color, RGBA(1, 0, 0))
    }

    func testSizeStepChangesSizeAtEveryZoom() {
        let sizes = TextContent.fontSizeSteps
        var zoom: CGFloat = 0.25
        while zoom <= 4.0 {
            for (i, size) in sizes.enumerated() {
                let screen = size * zoom
                XCTAssertEqual(TextContent.logicalSize(screenSize: screen, zoom: zoom), size, "size \(size) zoom \(zoom)")
                if i < sizes.count - 1 {
                    let up = TextContent.logicalSize(screenSize: TextContent.steppedScreenSize(screenSize: screen, zoom: zoom, direction: 1), zoom: zoom)
                    XCTAssertEqual(up, sizes[i + 1], "+ size \(size) zoom \(zoom)")
                }
                if i > 0 {
                    let down = TextContent.logicalSize(screenSize: TextContent.steppedScreenSize(screenSize: screen, zoom: zoom, direction: -1), zoom: zoom)
                    XCTAssertEqual(down, sizes[i - 1], "- size \(size) zoom \(zoom)")
                }
            }
            zoom += 0.01
        }
    }
}
