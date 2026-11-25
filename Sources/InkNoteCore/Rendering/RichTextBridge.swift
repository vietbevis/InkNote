import AppKit

/// Cầu nối giữa `TextContent` (value type, vẽ bằng CoreText) và NSAttributedString của NSTextView. Chỉ dùng trên main thread.
extension TextMetrics {
    public static func typingAttributes(_ style: TextStyle, align: TextAlign) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.alignment = align == .left ? .left : (align == .center ? .center : .right)
        var a: [NSAttributedString.Key: Any] = [
            .font: font(style), .foregroundColor: style.color.nsColor, .paragraphStyle: p,
        ]
        if style.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return a
    }

    public static func attributedString(_ tc: TextContent) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let ns = tc.string as NSString
        var pos = 0
        for run in tc.normalized().effectiveRuns() {
            let r = NSRange(location: pos, length: min(run.length, ns.length - pos))
            guard r.length > 0 else { break }
            out.append(NSAttributedString(string: ns.substring(with: r), attributes: typingAttributes(run.style, align: tc.align)))
            pos += r.length
        }
        return out
    }

    /// Kiểu của một đoạn thuộc tính NSTextView; thiếu thuộc tính nào thì lấy từ `fallback`.
    public static func style(from attrs: [NSAttributedString.Key: Any], fallback: TextStyle) -> TextStyle {
        var s = fallback
        if let f = attrs[.font] as? NSFont {
            s.fontSize = f.pointSize
            let t = f.fontDescriptor.symbolicTraits
            s.bold = t.contains(.bold); s.italic = t.contains(.italic)
        }
        s.underline = ((attrs[.underlineStyle] as? Int) ?? 0) != 0
        if let c = attrs[.foregroundColor] as? NSColor { s.color = RGBA(nsColor: c) }
        return s
    }
}

extension TextContent {
    /// Đọc lại runs từ attributed string (kết quả của NSTextView); `fill`, `align` và kiểu cơ sở giữ theo `box`.
    public init(attributed: NSAttributedString, keeping box: TextContent) {
        var tc = box
        tc.string = attributed.string
        var runs: [TextRun] = []
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length), options: []) { attrs, range, _ in
            runs.append(TextRun(length: range.length, style: TextMetrics.style(from: attrs, fallback: box.baseStyle)))
        }
        tc.runs = runs
        self = tc.normalized()
    }
}
