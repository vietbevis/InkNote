import AppKit

// MARK: - Text

public enum TextMetrics {
    public static func font(_ tc: TextContent) -> NSFont {
        tc.bold ? .boldSystemFont(ofSize: tc.fontSize) : .systemFont(ofSize: tc.fontSize)
    }

    public static func attributes(_ tc: TextContent) -> [NSAttributedString.Key: Any] {
        [.font: font(tc), .foregroundColor: tc.color.nsColor]
    }

    public static func height(_ tc: TextContent, width: CGFloat) -> CGFloat {
        let s = tc.string.isEmpty ? " " : tc.string
        let r = NSAttributedString(string: s, attributes: attributes(tc))
            .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(r.height) + 4
    }
}
