import Foundation

/// Lọc và sắp xếp cho Tìm tab (⌄ / ⇧⌘A): tab đang mở ở mọi cửa sổ và tab đã đóng gần đây. Thuần, không giao diện.
public enum TabSearch {
    public struct OpenItem: Equatable, Sendable {
        public var id: UUID            // tab id
        public var window: UUID        // InkWindowController.id
        public var title: String
        public var kind: NotebookKind? // nil = library tab
        public var lastViewed: Date

        public init(id: UUID, window: UUID, title: String, kind: NotebookKind?, lastViewed: Date) {
            self.id = id
            self.window = window
            self.title = title
            self.kind = kind
            self.lastViewed = lastViewed
        }
    }

    /// Every token of `query` (`LibraryFilter.searchTokens`) must occur in `LibraryFilter.normalize(title)`; blank query
    /// matches all. Sorted by `lastViewed`, newest first; equal dates keep input order.
    public static func open(_ items: [OpenItem], query: String) -> [OpenItem] {
        let tokens = LibraryFilter.searchTokens(query)
        return items.enumerated()
            .filter { matches($0.element.title, tokens: tokens) }
            .sorted { a, b in
                a.element.lastViewed != b.element.lastViewed ? a.element.lastViewed > b.element.lastViewed : a.offset < b.offset
            }
            .map(\.element)
    }

    /// Same matching; keeps input order (the store's order).
    public static func closed(_ items: [ClosedTab], query: String) -> [ClosedTab] {
        let tokens = LibraryFilter.searchTokens(query)
        return items.filter { matches($0.title, tokens: tokens) }
    }

    /// nil when count == 0. From nil: +1 → 0, −1 → count − 1. Otherwise current + delta clamped to 0...count − 1 (no wrap).
    public static func movedHighlight(_ current: Int?, by delta: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return delta >= 0 ? 0 : count - 1 }
        return min(max(current + delta, 0), count - 1)
    }

    /// now − date < 60 s (or negative) → "vừa xem"; < 1 h → "N phút"; < 24 h → "N giờ"; else "N ngày". N rounds down.
    public static func lastViewedLabel(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "vừa xem" }
        if seconds < 3600 { return "\(Int(seconds / 60)) phút" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) giờ" }
        return "\(Int(seconds / 86400)) ngày"
    }

    /// Subtitle of a recently-closed row, same buckets as `lastViewedLabel`: < 60 s (or negative) → "vừa đóng";
    /// < 1 h → "đóng N phút trước"; < 24 h → "đóng N giờ trước"; else "đóng N ngày trước". N rounds down.
    public static func closedLabel(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "vừa đóng" }
        if seconds < 3600 { return "đóng \(Int(seconds / 60)) phút trước" }
        if seconds < 86400 { return "đóng \(Int(seconds / 3600)) giờ trước" }
        return "đóng \(Int(seconds / 86400)) ngày trước"
    }

    private static func matches(_ title: String, tokens: [String]) -> Bool {
        guard !tokens.isEmpty else { return true }
        let t = LibraryFilter.normalize(title)
        return tokens.allSatisfy { t.contains($0) }
    }
}
