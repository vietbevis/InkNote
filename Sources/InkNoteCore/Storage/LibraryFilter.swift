import Foundation

/// Mục ở thanh bên thư viện.
public enum LibrarySection: String, CaseIterable, Identifiable, Sendable {
    case all, notebooks, whiteboards, recent
    /// "Đã xoá gần đây": không bao giờ chứa sổ đang sống (danh sách riêng, xem `filterTrash`).
    case trash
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

    public static func counts(_ metas: [NotebookMeta], trashCount: Int = 0, now: Date = Date()) -> [LibrarySection: Int] {
        var out: [LibrarySection: Int] = [:]
        for s in LibrarySection.allCases { out[s] = metas.reduce(0) { $0 + (belongs($1, to: s, now: now) ? 1 : 0) } }
        out[.trash] = trashCount
        return out
    }

    /// Tìm trong thùng rác (cùng cách tách từ như `filter`); xoá gần nhất trước, hoà thì theo id.
    public static func filterTrash(_ items: [TrashedNotebook], query: String) -> [TrashedNotebook] {
        let tokens = searchTokens(query)
        return items.filter { tokens.isEmpty || matches($0.meta.title, tokens: tokens) }
            .sorted { a, b in
                if a.deletedAt != b.deletedAt { return a.deletedAt > b.deletedAt }
                return a.id.uuidString < b.id.uuidString
            }
    }

    public static func belongs(_ m: NotebookMeta, to section: LibrarySection, now: Date) -> Bool {
        switch section {
        case .all: return true
        case .notebooks: return m.kind == .notebook
        case .whiteboards: return m.kind == .whiteboard
        case .recent: return now.timeIntervalSince(m.modified) <= recentInterval
        case .trash: return false
        }
    }

    /// Bỏ dấu, không phân biệt hoa thường; "đ" ↔ "d" (đ không phải chữ có dấu kết hợp nên phải đổi tay).
    public static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: vietnamese)
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
    }

    static func searchTokens(_ query: String) -> [String] {
        normalize(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// Mọi từ trong truy vấn đều phải xuất hiện trong tên (không theo thứ tự).
    private static func matches(_ title: String, tokens: [String]) -> Bool {
        let t = normalize(title)
        return tokens.allSatisfy { t.contains($0) }
    }

    static func sorted(_ metas: [NotebookMeta], by sort: LibrarySort) -> [NotebookMeta] {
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

/// Bản chụp danh sách sổ đã tiền xử lý để lọc/đếm nhanh: tên chuẩn hoá (bỏ dấu) tính một lần khi danh sách đổi,
/// không tính lại mỗi lần gõ phím hay mỗi lần `body` chạy.
public struct LibraryIndex: Sendable {
    public let metas: [NotebookMeta]
    private let normalized: [UUID: String]

    public init(_ metas: [NotebookMeta]) {
        self.metas = metas
        var n: [UUID: String] = [:]
        n.reserveCapacity(metas.count)
        for m in metas { n[m.id] = LibraryFilter.normalize(m.title) }
        normalized = n
    }

    public func normalizedTitle(of id: UUID) -> String? { normalized[id] }

    public func filter(section: LibrarySection, query: String, sort: LibrarySort, now: Date = Date()) -> [NotebookMeta] {
        let tokens = LibraryFilter.searchTokens(query)
        let matched = metas.filter { m in
            LibraryFilter.belongs(m, to: section, now: now)
                && (tokens.isEmpty || { let t = normalized[m.id] ?? LibraryFilter.normalize(m.title); return tokens.allSatisfy { t.contains($0) } }())
        }
        return LibraryFilter.sorted(matched, by: sort)
    }

    public func counts(trashCount: Int = 0, now: Date = Date()) -> [LibrarySection: Int] {
        LibraryFilter.counts(metas, trashCount: trashCount, now: now)
    }
}
