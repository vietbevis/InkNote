import AppKit

extension NSAttributedString.Key {
    /// Kiểu in đậm/nghiêng theo mô hình (bit 1 = đậm, bit 2 = nghiêng). NSTextStorage có thể thay `.font` bằng font dự phòng
    /// (emoji…) làm mất trait, nên khi đọc lại ưu tiên khoá này.
    static let inkNoteTraits = NSAttributedString.Key("InkNoteTraits")
    /// Màu tô nền theo mô hình ([r, g, b, a] — NSArray so sánh được nên NSTextStorage gộp run đúng).
    /// `.backgroundColor` chỉ để NSTextView vẽ khi soạn; khi đọc lại khoá này là chuẩn.
    static let inkNoteHighlight = NSAttributedString.Key("InkNoteHighlight")
}

/// Cầu nối giữa `TextContent` (value type, vẽ bằng CoreText) và NSAttributedString của NSTextView. Chỉ dùng trên main thread.
extension TextMetrics {
    public static func typingAttributes(_ style: TextStyle, align: TextAlign) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.alignment = align == .left ? .left : (align == .center ? .center : .right)
        var a: [NSAttributedString.Key: Any] = [
            .font: font(style), .foregroundColor: style.color.nsColor, .paragraphStyle: p,
            .inkNoteTraits: (style.bold ? 1 : 0) | (style.italic ? 2 : 0),
        ]
        if style.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let h = style.highlight {
            a[.backgroundColor] = h.nsColor
            a[.inkNoteHighlight] = [h.r, h.g, h.b, h.a]
        }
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
            if let bits = attrs[.inkNoteTraits] as? Int {
                s.bold = bits & 1 != 0; s.italic = bits & 2 != 0
            } else {
                let t = f.fontDescriptor.symbolicTraits
                s.bold = t.contains(.bold); s.italic = t.contains(.italic)
            }
        }
        // Gạch chân của IME (marked text) không phải gạch chân của người dùng.
        s.underline = attrs[.markedClauseSegment] == nil && ((attrs[.underlineStyle] as? Int) ?? 0) != 0
        if let c = attrs[.foregroundColor] as? NSColor { s.color = RGBA(nsColor: c) }
        if let h = attrs[.inkNoteHighlight] as? [Double], h.count == 4 {
            s.highlight = RGBA(h[0], h[1], h[2], h[3])
        } else if let bg = attrs[.backgroundColor] as? NSColor {
            s.highlight = RGBA(nsColor: bg)
        } else {
            s.highlight = nil
        }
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
