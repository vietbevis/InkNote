import AppKit
import XCTest
@testable import InkNoteCore

final class RichTextRenderingTests: XCTestCase {
    private let red = RGBA(1, 0, 0)

    private func richBox() -> TextContent {
        var tc = TextContent(string: "Xin chào thế giới", fontSize: 16, color: .ink)
        tc = tc.applying(.bold, to: NSRange(location: 0, length: 3))
        tc = tc.applying(.fontSize(24), to: NSRange(location: 0, length: 3))
        tc = tc.applying(.color(red), to: NSRange(location: 0, length: 3))
        tc = tc.applying(.italic, to: NSRange(location: 9, length: 8))
        tc = tc.applying(.underline, to: NSRange(location: 9, length: 8))
        tc = tc.applying(.color(RGBA(0, 0, 1)), to: NSRange(location: 9, length: 8))
        tc.align = .center
        tc.fill = RGBA(1, 0.95, 0.6)
        return tc
    }

    private func pixel(_ ctx: CGContext, _ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let d = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let i = y * ctx.bytesPerRow + x * 4
        return (d[i], d[i + 1], d[i + 2], d[i + 3])
    }

    func testBridgeRoundTripPreservesRuns() {
        let tc = richBox()
        XCTAssertEqual(tc.effectiveRuns().count, 3)
        XCTAssertEqual(TextContent(attributed: TextMetrics.attributedString(tc), keeping: tc), tc)
    }

    func testRoundTripAfterSimulatedTyping() {
        let tc = richBox()
        let runs = tc.effectiveRuns()
        let m = NSMutableAttributedString(attributedString: TextMetrics.attributedString(tc))
        let at = runs[0].length + 1      // trong run thứ hai
        let attrs = m.attributes(at: at, effectiveRange: nil)
        m.insert(NSAttributedString(string: "xyz", attributes: attrs), at: at)
        let back = TextContent(attributed: m, keeping: tc)
        XCTAssertEqual(back.effectiveRuns().map(\.length), runs.enumerated().map { $0.offset == 1 ? $0.element.length + 3 : $0.element.length })
        XCTAssertEqual(back.effectiveRuns().map(\.style), runs.map(\.style))
        XCTAssertEqual(back.string.count, tc.string.count + 3)
    }

    func testRoundTripVietnameseEmoji() {
        let s = "Tie\u{0302}\u{0301}ng Vie\u{0323}\u{0302}t 👍🏽 ok"
        var tc = TextContent(string: s, fontSize: 16, color: .ink)
        tc = tc.applying(.color(red), to: (s as NSString).range(of: "👍🏽"))
        tc = tc.applying(.bold, to: NSRange(location: 0, length: 5))
        let back = TextContent(attributed: TextMetrics.attributedString(tc), keeping: tc)
        XCTAssertEqual(back, tc)
        XCTAssertEqual(back.string.unicodeScalars.count, tc.string.unicodeScalars.count)
    }

    func testContentHeightGrowsWithLargerRun() {
        let plain = TextContent(string: "một hai ba bốn năm", fontSize: 16, color: .ink)
        let big = plain.applying(.fontSize(48), to: NSRange(location: 4, length: 3))
        XCTAssertGreaterThan(TextMetrics.contentHeight(big, width: 300), TextMetrics.contentHeight(plain, width: 300))
    }

    func testDrawFillPaintsOutsetArea() {
        var tc = TextContent(string: "", fontSize: 16, color: .ink)
        tc.fill = red
        let w = 300, h = 120
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        let frame = CGRect(x: 50, y: 30, width: 200, height: 60)
        TextMetrics.draw(tc, in: frame, ctx)
        let inside = pixel(ctx, Int(frame.minX) - 4, Int(frame.midY))
        XCTAssertEqual(inside.r, 255); XCTAssertEqual(inside.a, 255); XCTAssertEqual(inside.g, 0)
        XCTAssertEqual(pixel(ctx, Int(frame.minX) - 12, Int(frame.midY)).a, 0)
    }

    func testDrawElementClipTouchingOnlyFillOutsetStillDrawsFill() {
        var tc = TextContent(string: "", fontSize: 16, color: .ink)
        tc.fill = red
        let w = 300, h = 120
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        let frame = CGRect(x: 50, y: 30, width: 200, height: 60)
        let el = PageElement(frame: frame, content: .text(tc))
        // Clip chỉ chạm dải nền nới ra (cách frame 4-7pt), không chạm frame.
        let clip = CGRect(x: frame.minX - 7, y: frame.midY, width: 3, height: 3)
        ctx.clip(to: clip)
        PageRenderer.drawElement(el, frame: frame, in: ctx, assets: nil, clip: clip)
        let p = pixel(ctx, Int(frame.minX) - 6, Int(frame.midY) + 1)
        XCTAssertEqual(p.r, 255); XCTAssertEqual(p.a, 255)
    }

    func testEmojiInBoldItalicRunSurvivesFontFallback() {
        var box = TextContent(string: "a👍b", fontSize: 16, color: .ink, bold: true)
        box.italic = true
        let storage = NSTextStorage(attributedString: TextMetrics.attributedString(box))
        storage.fixAttributes(in: NSRange(location: 0, length: storage.length))
        let back = TextContent(attributed: storage, keeping: box)
        XCTAssertEqual(back.normalized(), box.normalized())
        XCTAssertEqual(back.effectiveRuns().count, 1)
    }

    func testMarkedTextUnderlineIsNotSaved() {
        var attrs = TextMetrics.typingAttributes(TextStyle(fontSize: 16, bold: false, italic: false, underline: false, color: .ink), align: .left)
        attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        attrs[.markedClauseSegment] = 0
        XCTAssertFalse(TextMetrics.style(from: attrs, fallback: TextContent(string: "x", fontSize: 16, color: .ink).baseStyle).underline)
    }

    func testVisualBoundsIncludesFill() {
        let frame = CGRect(x: 10, y: 10, width: 100, height: 40)
        var tc = TextContent(string: "a", fontSize: 16, color: .ink)
        XCTAssertEqual(PageElement(frame: frame, content: .text(tc)).visualBounds, frame)
        tc.fill = red
        XCTAssertEqual(PageElement(frame: frame, content: .text(tc)).visualBounds, frame.insetBy(dx: -8, dy: -6))
        XCTAssertEqual(PageElement(frame: frame, content: .image(asset: "x")).visualBounds, frame)
    }

    func testPageDiffDirtyRectUsesVisualBounds() {
        var tc = TextContent(string: "a", fontSize: 16, color: .ink)
        tc.fill = red
        let el = PageElement(frame: CGRect(x: 100, y: 100, width: 80, height: 30), content: .text(tc))
        let removed = PageDiff(pageID: UUID(), removedElements: [(0, el)])
        let added = PageDiff(pageID: UUID(), addedElements: [(0, el)])
        for d in [removed, added] {
            XCTAssertTrue(d.affectedBounds!.contains(el.visualBounds.insetBy(dx: -4, dy: -4)))
        }
    }

    func testContentBoundsUsesVisualBounds() {
        var tc = TextContent(string: "a", fontSize: 16, color: .ink)
        tc.fill = red
        let el = PageElement(frame: CGRect(x: 100, y: 100, width: 80, height: 30), content: .text(tc))
        let page = Page(size: Page.whiteboardNominalSize, background: .paper(.blank), strokes: [], elements: [el])
        XCTAssertTrue(PageRenderer.contentBounds(of: page)!.contains(el.visualBounds))
    }

    func testConcurrentRichDrawing() {
        let tc = richBox()
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            for _ in 0..<50 {
                let ctx = CGContext(data: nil, width: 300, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                TextMetrics.draw(tc, in: CGRect(x: 10, y: 10, width: 260, height: 90), ctx)
                _ = TextMetrics.contentHeight(tc, width: 200)
            }
        }
    }
}
