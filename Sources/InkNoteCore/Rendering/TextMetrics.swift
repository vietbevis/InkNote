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

    /// Dựng bố cục (framesetter dùng một lần rồi bỏ — không bao giờ chia sẻ giữa các luồng). Kết quả
    /// (CTFrame, chiều cao, hình tô nền) là bất biến nên lưu vào cache và vẽ song song được.
    static func buildLayout(_ tc: TextContent, width: CGFloat) -> TextLayout {
        let w = max(width, 1)
        let fs = CTFramesetterCreateWithAttributedString(ctAttributedString(tc, empty: true))
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            fs, CFRange(location: 0, length: 0), nil, CGSize(width: w, height: CGFloat.greatestFiniteMagnitude), nil)
        let path = CGPath(rect: CGRect(x: 0, y: -TextLayout.pathHeight, width: w, height: TextLayout.pathHeight), transform: nil)
        let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), path, nil)
        return TextLayout(height: ceil(size.height) + 4, frame: frame, highlights: highlightPaths(frame), isEmpty: tc.string.isEmpty)
    }

    /// Bố cục của `tc` ở bề rộng `width`, lấy từ cache nếu có.
    public static func layout(_ tc: TextContent, width: CGFloat, cache: TextLayoutCache = .shared) -> TextLayout {
        cache.layout(tc, width: width)
    }

    /// Chiều cao nội dung ở bề rộng `width` (đã cộng lề dưới 4pt).
    public static func contentHeight(_ tc: TextContent, width: CGFloat, cache: TextLayoutCache = .shared) -> CGFloat {
        layout(tc, width: width, cache: cache).height
    }

    public static func height(_ tc: TextContent, width: CGFloat) -> CGFloat { contentHeight(tc, width: width) }

    /// Gốc (baseline) từng dòng, tính từ góc trên-trái khung chữ (y hướng xuống) — để so với NSTextView.
    public static func lineOrigins(_ tc: TextContent, width: CGFloat) -> [CGPoint] {
        layout(tc, width: width).withFrame { frame in
            let n = CFArrayGetCount(CTFrameGetLines(frame))
            var origins = [CGPoint](repeating: .zero, count: n)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            let base = CTFrameGetPath(frame).boundingBoxOfPath.origin
            return origins.map { CGPoint(x: $0.x + base.x, y: -($0.y + base.y)) }
        }
    }

    /// Số dòng sau khi ngắt dòng ở bề rộng `width`.
    public static func lineCount(_ tc: TextContent, width: CGFloat) -> Int {
        layout(tc, width: width).withFrame { CFArrayGetCount(CTFrameGetLines($0)) }
    }

    /// Vẽ chữ vào `frame` trong context có gốc trên-trái (y hướng xuống). Không dùng AppKit → gọi được trên mọi luồng.
    public static func draw(_ tc: TextContent, in frame: CGRect, _ ctx: CGContext, cache: TextLayoutCache = .shared) {
        if let fill = tc.fill {
            let r = frame.insetBy(dx: -fillOutset.width, dy: -fillOutset.height)
            ctx.saveGState()
            ctx.setFillColor(fill.cgColor)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: fillCornerRadius, cornerHeight: fillCornerRadius, transform: nil))
            ctx.fillPath()
            ctx.restoreGState()
        }
        guard !tc.string.isEmpty else { return }
        // Khung cao hơn đường dẫn cache (hiếm) → bố cục riêng, không cache.
        let lay = frame.height > TextLayout.pathHeight ? tallLayout(tc, frame: frame) : layout(tc, width: frame.width, cache: cache)
        ctx.saveGState()
        ctx.translateBy(x: frame.minX, y: frame.minY)
        ctx.scaleBy(x: 1, y: -1)               // CoreText vẽ theo y hướng lên
        ctx.textMatrix = .identity
        for (color, p) in lay.highlights {
            ctx.setFillColor(color)
            ctx.addPath(p)
            ctx.fillPath()
        }
        lay.drawFrame(in: ctx)
        ctx.restoreGState()
    }

    /// Khung bao phần thực sự vẽ ra của hộp chữ (toạ độ trang): nền cả hộp (file cũ), tô nền theo đoạn và
    /// glyph từng dòng (bỏ khoảng trắng cuối dòng) — không tính phần trống của khung. nil nếu hộp không vẽ gì.
    public static func inkBounds(_ tc: TextContent, in frame: CGRect, cache: TextLayoutCache = .shared) -> CGRect? {
        var r = CGRect.null
        if tc.fill != nil { r = frame.insetBy(dx: -fillOutset.width, dy: -fillOutset.height) }
        guard !tc.string.isEmpty else { return r.isNull ? nil : r }
        let lay = frame.height > TextLayout.pathHeight ? tallLayout(tc, frame: frame) : layout(tc, width: frame.width, cache: cache)
        // Toạ độ path (y hướng lên, gốc ở góc trên-trái khung) → toạ độ trang (y hướng xuống), như `draw`.
        func toPage(_ b: CGRect) -> CGRect {
            CGRect(x: frame.minX + b.minX, y: frame.minY - b.maxY, width: b.width, height: b.height)
        }
        for (_, p) in lay.highlights { r = r.union(toPage(p.boundingBoxOfPath)) }
        lay.withFrame { f in
            let lines = CTFrameGetLines(f) as? [CTLine] ?? []
            guard !lines.isEmpty else { return }
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(f, CFRange(location: 0, length: 0), &origins)
            let base = CTFrameGetPath(f).boundingBoxOfPath.origin
            for (i, line) in lines.enumerated() {
                var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
                let w = CGFloat(CTLineGetTypographicBounds(line, &a, &d, &l)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
                guard w > 0.01 else { continue }
                let o = CGPoint(x: origins[i].x + base.x, y: origins[i].y + base.y)
                r = r.union(toPage(CGRect(x: o.x, y: o.y - d, width: w, height: a + d)))
            }
        }
        return r.isNull ? nil : r
    }

    private static func tallLayout(_ tc: TextContent, frame: CGRect) -> TextLayout {
        let fs = CTFramesetterCreateWithAttributedString(ctAttributedString(tc))
        let path = CGPath(rect: CGRect(x: 0, y: -frame.height, width: frame.width, height: frame.height), transform: nil)
        let f = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), path, nil)
        return TextLayout(height: frame.height, frame: f, highlights: highlightPaths(f), isEmpty: false)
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

/// Bố cục đã dựng của một hộp chữ ở một bề rộng. Bất biến → dùng chung giữa các luồng vẽ tile.
public final class TextLayout: @unchecked Sendable {
    /// Chiều cao đường dẫn bố cục (y từ 0 xuống −pathHeight); khung chữ cao hơn thì dựng riêng.
    static let pathHeight: CGFloat = 100_000
    public let height: CGFloat
    private let frame: CTFrame
    let highlights: [(CGColor, CGPath)]
    let isEmpty: Bool

    init(height: CGFloat, frame: CTFrame, highlights: [(CGColor, CGPath)], isEmpty: Bool) {
        self.height = height; self.frame = frame; self.highlights = highlights; self.isEmpty = isEmpty
    }

    private let statsLock = NSLock()
    private var activeDraws = 0
    private var peak = 0
    /// Số lần vẽ đồng thời lớn nhất từng thấy trên bố cục này (kiểm thử).
    var peakConcurrentDraws: Int { statsLock.lock(); defer { statsLock.unlock() }; return peak }

    /// Tài liệu Core Text không cam kết vẽ một CTFrame từ nhiều luồng cùng lúc là an toàn (CTFrame/CTLine có thể
    /// giữ bộ đệm nội bộ dựng lười khi vẽ). Một hộp chữ nằm vắt qua nhiều tile được vẽ song song → khoá theo bố cục:
    /// chỉ các lần vẽ CÙNG một hộp chờ nhau, các hộp khác vẫn vẽ song song.
    private let drawLock = NSLock()

    func drawFrame(in ctx: CGContext) {
        drawLock.lock()
        defer { drawLock.unlock() }
        statsLock.lock(); activeDraws += 1; peak = max(peak, activeDraws); statsLock.unlock()
        CTFrameDraw(frame, ctx)
        statsLock.lock(); activeDraws -= 1; statsLock.unlock()
    }

    /// Đọc CTFrame (dòng, gốc dòng) dưới cùng khoá với lần vẽ.
    func withFrame<T>(_ body: (CTFrame) -> T) -> T {
        drawLock.lock()
        defer { drawLock.unlock() }
        return body(frame)
    }
}

/// Cache bố cục chữ an toàn đa luồng theo khoá nội dung; mỗi nội dung giữ vài bề rộng gần nhất. Vị trí khung không
/// thuộc khoá → kéo/di chuyển hộp, vẽ lại tile, đo chiều cao lặp lại đều không dựng lại framesetter.
///
/// Kéo đổi cỡ một hộp tạo một bề rộng mới ở mỗi bước chuột: các bề rộng đó chỉ thay nhau trong ô của chính hộp ấy
/// (tối đa `widthsPerContent`), không chiếm thêm mục của NSCache → không đẩy bố cục các hộp khác ra ngoài.
public final class TextLayoutCache: @unchecked Sendable {
    public static let shared = TextLayoutCache(countLimit: 512)
    /// Số bề rộng giữ lại cho mỗi nội dung (bề rộng đang vẽ + một bề rộng trước đó).
    static let widthsPerContent = 2

    private final class Key: NSObject {
        let content: TextContent
        private let h: Int
        init(_ c: TextContent) { content = c; h = c.hashValue }
        override var hash: Int { h }
        override func isEqual(_ object: Any?) -> Bool {
            guard let o = object as? Key else { return false }
            return o.h == h && o.content == content
        }
    }

    /// Các bề rộng của một nội dung, mới dùng nhất đứng đầu. Chỉ đọc/ghi khi giữ `lock`.
    private final class Slots {
        var items: [(width: CGFloat, layout: TextLayout)] = []
    }

    private let cache = NSCache<Key, Slots>()
    private let lock = NSLock()
    private var builds = 0

    public init(countLimit: Int) { cache.countLimit = countLimit }

    /// Số lần đã dựng framesetter (cache trượt) — để kiểm thử.
    public var framesetterBuilds: Int { lock.lock(); defer { lock.unlock() }; return builds }

    func layout(_ tc: TextContent, width: CGFloat) -> TextLayout {
        let w = max(width, 1)
        let key = Key(tc)
        lock.lock()
        if let slots = cache.object(forKey: key), let i = slots.items.firstIndex(where: { $0.width == w }) {
            let hit = slots.items[i]
            if i > 0 { slots.items.remove(at: i); slots.items.insert(hit, at: 0) }
            lock.unlock()
            return hit.layout
        }
        lock.unlock()
        let built = TextMetrics.buildLayout(tc, width: w)
        lock.lock()
        defer { lock.unlock() }
        builds += 1
        let slots: Slots
        if let s = cache.object(forKey: key) { slots = s } else { slots = Slots(); cache.setObject(slots, forKey: key) }
        slots.items.removeAll { $0.width == w }   // luồng khác vừa dựng cùng bề rộng
        slots.items.insert((w, built), at: 0)
        if slots.items.count > Self.widthsPerContent { slots.items.removeLast(slots.items.count - Self.widthsPerContent) }
        return built
    }

    public func removeAll() { cache.removeAllObjects() }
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
