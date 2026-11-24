import AppKit
import CoreText

// MARK: - Text

/// Đo và vẽ chữ bằng CoreText (CTFramesetter) để an toàn khi vẽ ngoài main thread (tile nền) và
/// để NSTextView, số đo và nét vẽ cùng dùng một bộ font/thuộc tính.
public enum TextMetrics {
    public static func font(_ tc: TextContent) -> NSFont {
        tc.bold ? .boldSystemFont(ofSize: tc.fontSize) : .systemFont(ofSize: tc.fontSize)
    }

    /// Thuộc tính cho NSTextView đang soạn.
    public static func attributes(_ tc: TextContent) -> [NSAttributedString.Key: Any] {
        [.font: font(tc), .foregroundColor: tc.color.nsColor]
    }

    /// Cùng font (NSFont là CTFont) nhưng màu theo khoá của CoreText.
    private static func ctAttributedString(_ tc: TextContent, empty: Bool = false) -> CFAttributedString {
        let s = empty && tc.string.isEmpty ? " " : tc.string
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(tc),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): tc.color.cgColor,
        ]
        return NSAttributedString(string: s, attributes: attrs) as CFAttributedString
    }

    private static func framesetter(_ tc: TextContent, empty: Bool = false) -> CTFramesetter {
        CTFramesetterCreateWithAttributedString(ctAttributedString(tc, empty: empty))
    }

    public static func height(_ tc: TextContent, width: CGFloat) -> CGFloat {
        let fs = framesetter(tc, empty: true)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            fs, CFRange(location: 0, length: 0), nil,
            CGSize(width: max(width, 1), height: CGFloat.greatestFiniteMagnitude), nil)
        return ceil(size.height) + 4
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
        guard !tc.string.isEmpty else { return }
        let fs = framesetter(tc)
        let h = max(frame.height, 10_000)
        ctx.saveGState()
        ctx.translateBy(x: frame.minX, y: frame.minY)
        ctx.scaleBy(x: 1, y: -1)               // CoreText vẽ theo y hướng lên
        ctx.textMatrix = .identity
        let path = CGPath(rect: CGRect(x: 0, y: -h, width: frame.width, height: h), transform: nil)
        let ctFrame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(ctFrame, ctx)
        ctx.restoreGState()
    }
}
