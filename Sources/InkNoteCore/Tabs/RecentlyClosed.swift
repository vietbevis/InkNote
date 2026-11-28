import Combine
import Foundation

/// Một tab sổ đã đóng (để mở lại từ Tìm tab). Tab thư viện không được ghi.
public struct ClosedTab: Codable, Equatable, Sendable {
    public var notebook: UUID
    public var title: String
    public var kind: NotebookKind
    public var closedAt: Date

    public init(notebook: UUID, title: String, kind: NotebookKind, closedAt: Date) {
        self.notebook = notebook
        self.title = title
        self.kind = kind
        self.closedAt = closedAt
    }
}

/// Nơi lưu danh sách tab đã đóng (JSON `[ClosedTab]`).
public protocol RecentlyClosedStorage: AnyObject {
    func load() -> Data?
    func save(_ data: Data)
}

/// Lưu vào một file (ghi atomic); file không có hoặc không đọc được → `nil`.
public final class FileRecentlyClosedStorage: RecentlyClosedStorage {
    private let url: URL

    public init(url: URL) { self.url = url }

    public func load() -> Data? { try? Data(contentsOf: url) }

    public func save(_ data: Data) { try? data.write(to: url, options: .atomic) }
}

/// Lưu trong bộ nhớ (test).
public final class MemoryRecentlyClosedStorage: RecentlyClosedStorage {
    public private(set) var data: Data?

    public init(data: Data? = nil) { self.data = data }

    public func load() -> Data? { data }

    public func save(_ data: Data) { self.data = data }
}

/// Các tab đã đóng gần đây, mới nhất trước, mỗi sổ một lần, tối đa `limit`; lưu sau mỗi thay đổi.
@MainActor
public final class RecentlyClosedStore: ObservableObject {
    public static let limit = 10

    /// Most recently closed first, unique by `notebook`, at most `limit`.
    @Published public private(set) var items: [ClosedTab]
    private var storage: RecentlyClosedStorage

    /// Decodes `storage.load()` (JSON `[ClosedTab]`); nil or undecodable → []. Extra items beyond `limit` are dropped.
    public init(storage: RecentlyClosedStorage) {
        self.storage = storage
        items = Self.decode(storage)
    }

    private static func decode(_ storage: RecentlyClosedStorage) -> [ClosedTab] {
        let decoded = storage.load().flatMap { try? JSONDecoder().decode([ClosedTab].self, from: $0) } ?? []
        return Array(decoded.prefix(limit))
    }

    /// Đổi nơi lưu (thư viện đã chuyển) và đọc lại danh sách từ đó.
    public func relocate(to storage: RecentlyClosedStorage) {
        self.storage = storage
        items = Self.decode(storage)
    }

    /// Removes any item with the same notebook, inserts at 0, truncates to `limit`, saves.
    public func record(_ tab: ClosedTab) {
        var list = items.filter { $0.notebook != tab.notebook }
        list.insert(tab, at: 0)
        items = Array(list.prefix(Self.limit))
        save()
    }

    /// Saves only if something was removed.
    public func remove(notebook: UUID) {
        guard items.contains(where: { $0.notebook == notebook }) else { return }
        items.removeAll { $0.notebook == notebook }
        save()
    }

    /// Bỏ mọi mục có sổ nằm trong `notebooks`; lưu đúng một lần, và chỉ khi có mục bị bỏ.
    public func remove(notebooks: Set<UUID>) {
        guard items.contains(where: { notebooks.contains($0.notebook) }) else { return }
        items.removeAll { notebooks.contains($0.notebook) }
        save()
    }

    public func removeAll() {
        items = []
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        storage.save(data)
    }
}
