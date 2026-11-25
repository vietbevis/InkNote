import AppKit
import CoreText

// MARK: - Text

/// Đo và vẽ chữ bằng CoreText (CTFramesetter) để an toàn khi vẽ ngoài main thread (tile nền) và
/// để NSTextView, số đo và nét vẽ cùng dùng một bộ font/thuộc tính.
public enum TextMetrics {
    /// Phần nền hộp nới ra ngoài khung (pt) và bo góc.
    public static let fillOutset = CGSize(width: 8, height: 6)
    public static let fillCornerRadius: CGFloat = 6
    /// Lề trong giữa chữ và viền đứt khi soạn/chọn (đơn vị trang; bảng trắng nhân zoom). Chỉ là phần trang trí
    /// quanh khung chữ: `frame` lưu trong sổ vẫn là khung chữ, nên bố cục cũ không bị xê dịch.
    public static let boxPadding = CGSize(width: 10, height: 8)

    /// CTFont theo kiểu (font hệ thống + đậm/nghiêng). Không dùng AppKit → an toàn trên mọi luồng.
    public static func ctFont(_ style: TextStyle) -> CTFont {
        let size = max(style.fontSize, 1)
        let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        var traits: CTFontSymbolicTraits = []
        if style.bold { traits.insert(.traitBold) }
        if style.italic { traits.insert(.traitItalic) }
        if traits.isEmpty { return base }
        if let f = CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) {
            if !style.italic || CTFontGetSymbolicTraits(f).contains(.traitItalic) { return f }
        }
        // Không có biến thể nghiêng → nghiêng giả bằng ma trận skew.
        var m = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        let boldBase = style.bold ? (CTFontCreateCopyWithSymbolicTraits(base, size, nil, .traitBold, .traitBold) ?? base) : base
        return CTFontCreateCopyWithAttributes(boldBase, size, &m, nil)
    }

    /// NSFont của cùng một CTFont (toll-free) để NSTextView và CoreText dùng đúng một font.
    public static func font(_ style: TextStyle) -> NSFont { unsafeBitCast(ctFont(style), to: NSFont.self) }
    public static func font(_ tc: TextContent) -> NSFont { font(tc.baseStyle) }

    /// Thuộc tính cho NSTextView đang soạn.
    public static func attributes(_ tc: TextContent) -> [NSAttributedString.Key: Any] {
        typingAttributes(tc.baseStyle, align: tc.align)
    }

    private static func ctAlignment(_ a: TextAlign) -> CTTextAlignment {
        switch a { case .left: return .left; case .center: return .center; case .right: return .right }
    }

    private static func ctAttributedString(_ tc: TextContent, empty: Bool = false) -> CFAttributedString {
        var align = ctAlignment(tc.align)
        let para: CTParagraphStyle = withUnsafeBytes(of: &align) { raw in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: raw.baseAddress!)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let out = NSMutableAttributedString()
        func attrs(_ s: TextStyle) -> [NSAttributedString.Key: Any] {
            var a: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): ctFont(s),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): s.color.cgColor,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): para,
            ]
            if s.underline {
                a[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] = CTUnderlineStyle.single.rawValue
            }
            // CoreText không vẽ màu nền → khoá riêng, `draw` tự tô trước khi vẽ chữ.
            if let h = s.highlight { a[highlightKey] = h.cgColor }
            return a
        }
        if tc.string.isEmpty {
            out.append(NSAttributedString(string: empty ? " " : "", attributes: attrs(tc.baseStyle)))
            return out as CFAttributedString
        }
        let ns = tc.string as NSString
        var pos = 0
        for run in tc.normalized().effectiveRuns() {
            let r = NSRange(location: pos, length: min(run.length, ns.length - pos))
            guard r.length > 0 else { break }
            out.append(NSAttributedString(string: ns.substring(with: r), attributes: attrs(run.style)))
            pos += r.length
        }
        return out as CFAttributedString
    }

    /// Khoá thuộc tính CoreText mang màu tô nền (CGColor) của một đoạn.
    static let highlightKey = NSAttributedString.Key("InkNoteHighlightCG")

    private static func framesetter(_ tc: TextContent, empty: Bool = false) -> CTFramesetter {
        CTFramesetterCreateWithAttributedString(ctAttributedString(tc, empty: empty))
    }

    /// Chiều cao nội dung ở bề rộng `width` (đã cộng lề dưới 4pt).
    public static func contentHeight(_ tc: TextContent, width: CGFloat) -> CGFloat {
        let fs = framesetter(tc, empty: true)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            fs, CFRange(location: 0, length: 0), nil,
            CGSize(width: max(width, 1), height: CGFloat.greatestFiniteMagnitude), nil)
        return ceil(size.height) + 4
    }

    public static func height(_ tc: TextContent, width: CGFloat) -> CGFloat { contentHeight(tc, width: width) }

    /// Gốc (baseline) từng dòng, tính từ góc trên-trái khung chữ (y hướng xuống) — để so với NSTextView.
    public static func lineOrigins(_ tc: TextContent, width: CGFloat) -> [CGPoint] {
        let fs = framesetter(tc, empty: true)
        let h: CGFloat = 100_000
        let path = CGPath(rect: CGRect(x: 0, y: -h, width: max(width, 1), height: h), transform: nil)
        let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), path, nil)
        let n = CFArrayGetCount(CTFrameGetLines(frame))
        var origins = [CGPoint](repeating: .zero, count: n)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let base = path.boundingBoxOfPath.origin
        return origins.map { CGPoint(x: $0.x + base.x, y: -($0.y + base.y)) }
    }

    /// Số dòng sau khi ngắt dòng ở bề rộng `width`.
    public static func lineCount(_ tc: TextContent, width: CGFloat) -> Int {
        let fs = framesetter(tc, empty: true)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: max(width, 1), height: 100_000), transform: nil)
        let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), path, nil)
        return CFArrayGetCount(CTFrameGetLines(frame))
    }

    /// Vẽ chữ vào `frame` trong context có gốc trên-trái (y hướng xuống). Không dùng AppKit → gọi được trên mọi luồng.
    public static func draw(_ tc: TextContent, in frame: CGRect, _ ctx: CGContext) {
        if let fill = tc.fill {
            let r = frame.insetBy(dx: -fillOutset.width, dy: -fillOutset.height)
            ctx.saveGState()
            ctx.setFillColor(fill.cgColor)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: fillCornerRadius, cornerHeight: fillCornerRadius, transform: nil))
            ctx.fillPath()
            ctx.restoreGState()
        }
        guard !tc.string.isEmpty else { return }
        let fs = framesetter(tc)
        let h = max(frame.height, 10_000)
        ctx.saveGState()
        ctx.translateBy(x: frame.minX, y: frame.minY)
        ctx.scaleBy(x: 1, y: -1)               // CoreText vẽ theo y hướng lên
        ctx.textMatrix = .identity
        let path = CGPath(rect: CGRect(x: 0, y: -h, width: frame.width, height: h), transform: nil)
        let ctFrame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), path, nil)
        for (color, p) in highlightPaths(ctFrame) {
            ctx.setFillColor(color)
            ctx.addPath(p)
            ctx.fillPath()
        }
        CTFrameDraw(ctFrame, ctx)
        ctx.restoreGState()
    }

    /// Hình tô nền theo đoạn (toạ độ của path CTFrame, y hướng lên), gộp theo màu.
    ///
    /// Mỗi dòng phủ từ đỉnh ascent tới đáy descent; giữa hai dòng liền nhau ranh giới đặt ở giữa khoảng cách
    /// (đáy dòng trên … đỉnh dòng dưới) → các dải liền mạch, không hở, không chồng. Mọi hình chữ nhật cùng màu
    /// nằm trong một path và được tô một lần, nên mép chung không bị khử răng cưa hai lần (không có vệt mờ/đậm).
    static func highlightPaths(_ frame: CTFrame) -> [(CGColor, CGPath)] {
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        guard !lines.isEmpty else { return [] }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        // Gốc dòng tính từ góc dưới-trái khung bao của path → đổi về toạ độ của path.
        let base = CTFrameGetPath(frame).boundingBoxOfPath.origin
        origins = origins.map { CGPoint(x: $0.x + base.x, y: $0.y + base.y) }
        var metrics: [(ascent: CGFloat, descent: CGFloat)] = []
        for line in lines {
            var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &a, &d, &l)
            metrics.append((a, d))
        }
        var out: [(CGColor, CGMutablePath)] = []
        for (i, line) in lines.enumerated() {
            let o = origins[i]
            var top = o.y + metrics[i].ascent
            var bottom = o.y - metrics[i].descent
            if i > 0 {
                let prevBottom = origins[i - 1].y - metrics[i - 1].descent
                top = (prevBottom + top) / 2
            }
            if i + 1 < lines.count {
                let nextTop = origins[i + 1].y + metrics[i + 1].ascent
                bottom = (bottom + nextTop) / 2
            }
            guard top > bottom else { continue }
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let attrs = CTRunGetAttributes(run) as NSDictionary
                guard let raw = attrs[highlightKey.rawValue], CFGetTypeID(raw as CFTypeRef) == CGColor.typeID else { continue }
                let color = raw as! CGColor
                let range = CTRunGetStringRange(run)
                let x0 = CTLineGetOffsetForStringIndex(line, range.location, nil)
                let w = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
                guard w > 0 else { continue }
                let r = CGRect(x: o.x + x0, y: bottom, width: w, height: top - bottom)
                if let k = out.firstIndex(where: { $0.0 == color }) { out[k].1.addRect(r) } else {
                    let p = CGMutablePath(); p.addRect(r); out.append((color, p))
                }
            }
        }
        return out
    }
}

extension PageElement {
    /// Khung hiển thị: hộp chữ = khung chữ + lề trong (gồm cả phần nền cũ nới ra 8×6). Dùng cho hit-test,
    /// viền chọn, dirty rect, tile.
    public var visualBounds: CGRect { Self.visualBounds(content, frame: frame) }

    public static func visualBounds(_ content: ElementContent, frame: CGRect) -> CGRect {
        if case .text = content { return frame.insetBy(dx: -TextMetrics.boxPadding.width, dy: -TextMetrics.boxPadding.height) }
        return frame
    }
}
