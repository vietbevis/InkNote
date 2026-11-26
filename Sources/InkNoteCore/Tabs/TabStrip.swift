import Foundation

/// Thứ tự các tab của một cửa sổ và tab đang chọn. Thuần dữ liệu, không biết gì về UI.
public struct TabStrip: Equatable, Sendable {
    public private(set) var ids: [UUID]
    /// `nil` chỉ khi dải tab rỗng.
    public private(set) var selected: UUID?

    public init(ids: [UUID] = [], selected: UUID? = nil) {
        self.ids = ids
        if let selected, ids.contains(selected) {
            self.selected = selected
        } else {
            self.selected = ids.first
        }
    }

    public var count: Int { ids.count }
    public var isEmpty: Bool { ids.isEmpty }
    public var selectedIndex: Int? { selected.flatMap { index(of: $0) } }

    public func index(of id: UUID) -> Int? { ids.firstIndex(of: id) }

    public mutating func insert(_ id: UUID, at index: Int, select: Bool = true) {
        guard !ids.contains(id) else { return }
        ids.insert(id, at: min(max(index, 0), ids.count))
        if select || selected == nil { selected = id }
    }

    public mutating func insertAfterSelected(_ id: UUID, select: Bool = true) {
        insert(id, at: (selectedIndex ?? ids.count - 1) + 1, select: select)
    }

    /// Trả về chỉ số cũ của tab; `nil` nếu không có tab đó.
    @discardableResult
    public mutating func remove(_ id: UUID) -> Int? {
        guard let i = index(of: id) else { return nil }
        ids.remove(at: i)
        if selected == id {
            selected = ids.isEmpty ? nil : ids[min(i, ids.count - 1)]
        }
        return i
    }

    /// `index` là chỉ số cuối cùng của tab sau khi di chuyển.
    public mutating func move(_ id: UUID, to index: Int) {
        guard let from = self.index(of: id) else { return }
        ids.remove(at: from)
        ids.insert(id, at: min(max(index, 0), ids.count))
    }

    public mutating func select(_ id: UUID) {
        if ids.contains(id) { selected = id }
    }

    public func neighbor(of id: UUID, offset: Int) -> UUID? {
        guard let i = index(of: id) else { return nil }
        let n = ids.count
        return ids[((i + offset) % n + n) % n]
    }

    /// ⌃1…⌃8 chọn tab thứ n, ⌃9 chọn tab cuối.
    public func id(forShortcut n: Int) -> UUID? {
        switch n {
        case 1...8: return n <= ids.count ? ids[n - 1] : nil
        case 9: return ids.last
        default: return nil
        }
    }

    public func ids(rightOf id: UUID) -> [UUID] {
        guard let i = index(of: id) else { return [] }
        return Array(ids[(i + 1)...])
    }

    public func ids(otherThan id: UUID) -> [UUID] { ids.filter { $0 != id } }
}
