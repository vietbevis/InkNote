import Foundation

/// Một sổ trong "Đã xoá gần đây": nằm ở `<thư viện>/.trash/<uuid>/`.
public struct TrashedNotebook: Identifiable, Hashable, Sendable {
    public var meta: NotebookMeta
    public var deletedAt: Date
    public var id: UUID { meta.id }

    public init(meta: NotebookMeta, deletedAt: Date) {
        self.meta = meta
        self.deletedAt = deletedAt
    }

    /// "còn N ngày": ceil((thời hạn − tuổi) / 1 ngày), giới hạn trong 1...30.
    public func daysLeft(now: Date = Date()) -> Int {
        let remaining = LibraryTrash.retention - now.timeIntervalSince(deletedAt)
        let days = Int((remaining / 86_400).rounded(.up))
        return min(max(days, 1), LibraryTrash.retentionDays)
    }

    /// now − deletedAt >= `LibraryTrash.retention` (đúng 30 ngày là hết hạn).
    public func isExpired(now: Date = Date()) -> Bool {
        now.timeIntervalSince(deletedAt) >= LibraryTrash.retention
    }
}

public enum LibraryTrash {
    public static let folderName = ".trash"
    public static let deletedFile = "deleted.json"
    public static let retentionDays = 30
    public static let retention: TimeInterval = 30 * 24 * 3600
}

public enum TrashRestoreResult: Equatable, Sendable { case restored, alreadyInLibrary, failed }

/// Nội dung `deleted.json`.
struct TrashDeletedRecord: Codable {
    var deletedAt: Date
}
