import Foundation

/// Mục ở thanh bên thư viện.
public enum LibrarySection: String, CaseIterable, Identifiable, Sendable {
    case all, notebooks, whiteboards, recent
    public var id: String { rawValue }
}

/// Cách sắp xếp thẻ trong thư viện.
public enum LibrarySort: String, CaseIterable, Identifiable, Sendable {
    /// Mới sửa trước.
    case modified
    /// Tên A–Z theo thứ tự chữ cái tiếng Việt (số so sánh theo giá trị: "Chương 2" < "Chương 10").
    case title
    public var id: String { rawValue }
}

/// Lọc/tìm/sắp xếp danh sách sổ cho thư viện — thuần, không phụ thuộc giao diện.
public enum LibraryFilter {
    /// "Gần đây" = sửa trong vòng 7 ngày.
    public static let recentInterval: TimeInterval = 7 * 24 * 3600
    private static let vietnamese = Locale(identifier: "vi_VN")

    public static func filter(_ metas: [NotebookMeta], section: LibrarySection, query: String,
                              sort: LibrarySort, now: Date = Date()) -> [NotebookMeta] {
        let tokens = searchTokens(query)
        let matched = metas.filter { m in
            belongs(m, to: section, now: now) && (tokens.isEmpty || matches(m.title, tokens: tokens))
        }
        return sorted(matched, by: sort)
    }

    public static func counts(_ metas: [NotebookMeta], now: Date = Date()) -> [LibrarySection: Int] {
        var out: [LibrarySection: Int] = [:]
        for s in LibrarySection.allCases { out[s] = metas.reduce(0) { $0 + (belongs($1, to: s, now: now) ? 1 : 0) } }
        return out
    }

    public static func belongs(_ m: NotebookMeta, to section: LibrarySection, now: Date) -> Bool {
        switch section {
        case .all: return true
        case .notebooks: return m.kind == .notebook
        case .whiteboards: return m.kind == .whiteboard
        case .recent: return now.timeIntervalSince(m.modified) <= recentInterval
        }
    }

    /// Bỏ dấu, không phân biệt hoa thường; "đ" ↔ "d" (đ không phải chữ có dấu kết hợp nên phải đổi tay).
    public static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: vietnamese)
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
    }

    private static func searchTokens(_ query: String) -> [String] {
        normalize(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// Mọi từ trong truy vấn đều phải xuất hiện trong tên (không theo thứ tự).
    private static func matches(_ title: String, tokens: [String]) -> Bool {
        let t = normalize(title)
        return tokens.allSatisfy { t.contains($0) }
    }

    private static func sorted(_ metas: [NotebookMeta], by sort: LibrarySort) -> [NotebookMeta] {
        metas.sorted { a, b in
            switch sort {
            case .modified:
                if a.modified != b.modified { return a.modified > b.modified }
            case .title:
                let r = a.title.compare(b.title, options: [.caseInsensitive, .numeric], range: nil, locale: vietnamese)
                if r != .orderedSame { return r == .orderedAscending }
                if a.modified != b.modified { return a.modified > b.modified }
            }
            return a.id.uuidString < b.id.uuidString
        }
    }
}
