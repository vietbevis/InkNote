import AppKit
import CoreText
import XCTest
@testable import InkNoteCore

/// Tô nền theo đoạn ("màu nền" = bút dạ quang phía sau chữ bôi đen), thay cho nền cả hộp.
final class HighlightTests: XCTestCase {
    private let yellow = RGBA(1, 1, 0)
    private let blue = RGBA(0.5, 0.8, 1)

    private func base(_ s: String) -> TextContent { TextContent(string: s, fontSize: 16, color: RGBA(0, 0, 0)) }

    // MARK: Model

    func testLegacyStyleDecodesWithoutHighlight() throws {
        let json = #"{"fontSize":16,"bold":true,"italic":false,"underline":false,"color":{"r":0,"g":0,"b":0,"a":1}}"#
        let s = try JSONDecoder().decode(TextStyle.self, from: Data(json.utf8))
        XCTAssertNil(s.highlight)
        XCTAssertTrue(s.bold)
        var h = s; h.highlight = yellow
        XCTAssertEqual(try JSONDecoder().decode(TextStyle.self, from: JSONEncoder().encode(h)), h)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(s), as: UTF8.self).contains("highlight"))
    }

    func testHighlightAppliesToRangeOnly() {
        let tc = base("ABCDEF").applying(.highlight(yellow), to: NSRange(location: 2, length: 2))
        XCTAssertEqual(tc.string, "ABCDEF")
        XCTAssertEqual(tc.styles(in: NSRange(location: 2, length: 2)).highlight, .uniform(yellow))
        XCTAssertEqual(tc.styles(in: NSRange(location: 0, length: 2)).highlight, .off)
        XCTAssertEqual(tc.styles(in: NSRange(location: 4, length: 2)).highlight, .off)
        XCTAssertEqual(tc.styles(in: NSRange(location: 1, length: 2)).highlight, .mixed)
        XCTAssertNil(tc.fill, "không còn nền cả hộp")
    }

    func testMixedColours() {
        var tc = base("ABCDEF").applying(.highlight(yellow), to: NSRange(location: 0, length: 3))
        tc = tc.applying(.highlight(blue), to: NSRange(location: 3, length: 3))
        XCTAssertEqual(tc.styles(in: nil).highlight, .mixed)
        XCTAssertEqual(tc.styles(in: NSRange(location: 3, length: 3)).highlight, .uniform(blue))
    }

    func testSameColourTogglesOffAndNilClears() {
        let r = NSRange(location: 1, length: 3)
        let on = base("ABCDEF").applying(.highlight(yellow), to: r)
        let off = on.applying(.highlight(yellow), to: r)
        XCTAssertEqual(off.styles(in: r).highlight, .off)
        XCTAssertEqual(off.normalized(), base("ABCDEF").normalized())
        // Màu khác → thay màu, không bỏ.
        XCTAssertEqual(on.applying(.highlight(blue), to: r).styles(in: r).highlight, .uniform(blue))
        // Chỉ phủ một phần → bấm cùng màu thì phủ hết (không bỏ).
        let partial = on.applying(.highlight(yellow), to: NSRange(location: 0, length: 6))
        XCTAssertEqual(partial.styles(in: nil).highlight, .uniform(yellow))
        XCTAssertEqual(on.applying(.highlight(nil), to: NSRange(location: 0, length: 6)).styles(in: nil).highlight, .off)
    }

    func testWholeBoxHighlightAndDefaults() {
        let all = base("ABC").applying(.highlight(yellow), to: nil)
        XCTAssertEqual(all.styles(in: nil).highlight, .uniform(yellow))
        XCTAssertEqual(all.applying(.highlight(yellow), to: nil).styles(in: nil).highlight, .off)
        // Kiểu mặc định (chuỗi rỗng) giữ highlight cho chữ gõ sau.
        let d = TextContent(string: "", fontSize: 16, color: .ink).applying(.highlight(blue), to: nil)
        XCTAssertEqual(d.baseStyle.highlight, blue)
        XCTAssertEqual(d.styles(in: nil).highlight, .uniform(blue))
    }

    // MARK: Bridge

    func testBridgeRoundTripKeepsHighlightAndSetsBackgroundColor() {
        let tc = base("Xin chào thế giới 👍").applying(.highlight(yellow), to: NSRange(location: 4, length: 4))
        let a = TextMetrics.attributedString(tc)
        XCTAssertNotNil(a.attribute(.backgroundColor, at: 5, effectiveRange: nil), "NSTextView phải vẽ được nền khi soạn")
        XCTAssertNil(a.attribute(.backgroundColor, at: 1, effectiveRange: nil))
        XCTAssertEqual(TextContent(attributed: a, keeping: tc), tc)
        // NSTextStorage sửa thuộc tính (font dự phòng…) vẫn giữ đúng màu của mô hình.
        let storage = NSTextStorage(attributedString: a)
        storage.fixAttributes(in: NSRange(location: 0, length: storage.length))
        XCTAssertEqual(TextContent(attributed: storage, keeping: tc), tc)
    }

    // MARK: Rendering

    private func bitmap(_ w: Int, _ h: Int) -> CGContext {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        return ctx
    }

    private func px(_ ctx: CGContext, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        let d = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let i = y * ctx.bytesPerRow + x * 4
        return (Int(d[i]), Int(d[i + 1]), Int(d[i + 2]), Int(d[i + 3]))
    }

    /// Pixel có màu tô vàng (không phải chữ đen, không trong suốt).
    private func isYellow(_ p: (r: Int, g: Int, b: Int, a: Int)) -> Bool { p.a > 200 && p.r > 200 && p.g > 200 && p.b < 80 }

    private func width(_ s: String, _ style: TextStyle) -> CGFloat {
        NSAttributedString(string: s, attributes: [.font: TextMetrics.font(style)]).size().width
    }

    func testHighlightMidLinePaintsOnlyTheWord() {
        let s = "aaaa BBBB cccc"
        let tc = base(s).applying(.highlight(yellow), to: (s as NSString).range(of: "BBBB"))
        let ctx = bitmap(400, 60)
        let frame = CGRect(x: 20, y: 10, width: 360, height: 40)
        TextMetrics.draw(tc, in: frame, ctx)
        let st = tc.baseStyle
        let x0 = frame.minX + width("aaaa ", st), x1 = frame.minX + width("aaaa BBBB", st)
        // Cột vàng liền nhau đúng khoảng của từ.
        var cols: [Int] = []
        for x in 0..<400 where (10..<50).contains(where: { isYellow(px(ctx, x, $0)) }) { cols.append(x) }
        XCTAssertFalse(cols.isEmpty, "từ được tô phải có màu nền")
        guard let lo = cols.first, let hi = cols.last else { return }
        XCTAssertEqual(CGFloat(lo), x0, accuracy: 2)
        XCTAssertEqual(CGFloat(hi + 1), x1, accuracy: 2)
        XCTAssertEqual(cols.count, hi - lo + 1, "không hở giữa các ký tự")
        // Từ bên cạnh không bị tô.
        for x in Int(frame.minX)..<Int(x0) - 2 { for y in 10..<50 { XCTAssertFalse(isYellow(px(ctx, x, y)), "(\(x),\(y))") } }
    }

    func testMultiLineHighlightHasNoGapsOrOverlaps() {
        let s = "một hai ba bốn năm sáu bảy tám chín mười"
        let half = RGBA(1, 1, 0, 0.5)
        let tc = base(s).applying(.highlight(half), to: NSRange(location: 0, length: (s as NSString).length))
        let frame = CGRect(x: 10, y: 10, width: 90, height: 200)
        XCTAssertGreaterThanOrEqual(TextMetrics.lineCount(tc, width: frame.width), 3)
        let ctx = bitmap(120, 240)
        TextMetrics.draw(tc, in: frame, ctx)
        // Cột x = 14 (trong mọi dòng): alpha nền phải đều từ trên xuống dưới — không khe (alpha 0), không chồng (alpha lớn hơn).
        let x = 14
        let rows = (0..<240).filter { px(ctx, x, $0).a > 0 }
        guard let top = rows.first, let bottom = rows.last else { return XCTFail("không có nền") }
        XCTAssertGreaterThan(bottom - top, 40, "nhiều dòng")
        XCTAssertEqual(rows.count, bottom - top + 1, "khe hở giữa các dòng")
        // Bỏ qua pixel có nét chữ: nền vàng thuần (premultiplied) có r = g = alpha, b = 0; chữ đen làm r, g < alpha.
        func pure(_ p: (r: Int, g: Int, b: Int, a: Int)) -> Bool {
            let rOK = abs(p.r - p.a) <= 2
            let gOK = abs(p.g - p.a) <= 2
            return p.b < 4 && rOK && gOK
        }
        var alphas: [Int] = []
        for y in (top + 1)..<bottom { let p = px(ctx, x, y); if pure(p) { alphas.append(p.a) } }
        XCTAssertFalse(alphas.isEmpty)
        XCTAssertLessThanOrEqual(alphas.max()!, 130, "hai dòng chồng nhau làm đậm màu")
        XCTAssertGreaterThanOrEqual(alphas.min()!, 125)
    }

    func testHighlightDrawsOffMainLikeOnMain() {
        let tc = base("aaaa BBBB cccc").applying(.highlight(yellow), to: NSRange(location: 5, length: 4))
        func render() -> Data {
            let ctx = bitmap(300, 50)
            TextMetrics.draw(tc, in: CGRect(x: 10, y: 10, width: 280, height: 30), ctx)
            return Data(bytes: ctx.data!, count: ctx.bytesPerRow * 50)
        }
        let main = render()
        let box = LockedBox<[Data]>([])
        DispatchQueue.concurrentPerform(iterations: 4) { _ in box.mutate { $0.append(render()) } }
        XCTAssertEqual(box.value.count, 4)
        for d in box.value { XCTAssertEqual(d, main) }
    }
}
