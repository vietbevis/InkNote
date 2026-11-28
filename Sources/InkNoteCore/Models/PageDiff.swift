import Foundation

/// Thuộc tính cấp trang (không gồm nét/phần tử) — dùng cho `PageDiff`.
public struct PageMeta: Equatable, Sendable {
    public var background: PageBackground
    public var paperColor: RGBA
    public var size: CGSize
    public init(background: PageBackground, paperColor: RGBA, size: CGSize) {
        self.background = background; self.paperColor = paperColor; self.size = size
    }
    public init(_ p: Page) { self.init(background: p.background, paperColor: p.paperColor, size: p.size) }
}

/// Khác biệt giữa hai phiên bản của MỘT trang, dùng làm bước undo/redo thay cho bản sao cả trang.
///
/// Ngữ nghĩa:
/// - `removed*`: phần tử của trang cũ mà id không còn trong trang mới, hoặc nội dung đã đổi (kèm chỉ số trong trang cũ).
/// - `added*`: phần tử của trang mới mà id không có trong trang cũ, hoặc nội dung đã đổi (kèm chỉ số trong trang mới).
/// - `revert` (trang đang là "mới" → về "cũ"): xoá mọi id trong `added`, rồi chèn `removed` tại chỉ số cũ theo thứ tự tăng dần.
/// - `apply` đối xứng.
///
/// BẤT BIẾN (invariant): các phần tử chung (không đổi) giữ nguyên thứ tự tương đối giữa cũ và mới.
/// Mọi thao tác của trình soạn thảo đều thoả điều này (thêm cuối, xoá, thay tại chỗ, tẩy thay nét bằng các mảnh tại chỗ),
/// nên việc chèn lại theo chỉ số tăng dần khôi phục chính xác thứ tự ban đầu. Thao tác đổi thứ tự (nếu có) phải dùng
/// snapshot toàn trang (`.pages`).
public struct PageDiff: Sendable {
    public var pageID: UUID
    public var removedStrokes: [(index: Int, stroke: Stroke)]
    public var addedStrokes: [(index: Int, stroke: Stroke)]
    public var removedElements: [(index: Int, element: PageElement)]
    public var addedElements: [(index: Int, element: PageElement)]
    public var oldMeta: PageMeta?
    public var newMeta: PageMeta?

    public init(pageID: UUID,
                removedStrokes: [(index: Int, stroke: Stroke)] = [],
                addedStrokes: [(index: Int, stroke: Stroke)] = [],
                removedElements: [(index: Int, element: PageElement)] = [],
                addedElements: [(index: Int, element: PageElement)] = [],
                oldMeta: PageMeta? = nil, newMeta: PageMeta? = nil) {
        self.pageID = pageID
        self.removedStrokes = removedStrokes
        self.addedStrokes = addedStrokes
        self.removedElements = removedElements
        self.addedElements = addedElements
        self.oldMeta = oldMeta
        self.newMeta = newMeta
    }

    public var isEmpty: Bool {
        removedStrokes.isEmpty && addedStrokes.isEmpty && removedElements.isEmpty && addedElements.isEmpty
            && oldMeta == nil && newMeta == nil
    }

    /// Vùng (toạ độ trang) bị ảnh hưởng: hợp bounds các nét và khung phần tử bị thêm/xoá.
    /// nil khi thuộc tính trang (nền, màu giấy, kích thước) đổi → cần vẽ lại cả trang.
    public var affectedBounds: CGRect? {
        if oldMeta != nil || newMeta != nil { return nil }
        var r = CGRect.null
        for s in removedStrokes where !s.stroke.bounds.isNull { r = r.union(s.stroke.bounds) }
        for s in addedStrokes where !s.stroke.bounds.isNull { r = r.union(s.stroke.bounds) }
        for e in removedElements { r = r.union(e.element.visualBounds.insetBy(dx: -4, dy: -4)) }
        for e in addedElements { r = r.union(e.element.visualBounds.insetBy(dx: -4, dy: -4)) }
        return r.isNull ? nil : r
    }

    // MARK: Fast paths

    /// Thêm một nét vào cuối trang — không cần quét cả trang.
    public static func appendStroke(_ s: Stroke, at index: Int, pageID: UUID) -> PageDiff {
        PageDiff(pageID: pageID, addedStrokes: [(index, s)])
    }

    public static func appendElement(_ e: PageElement, at index: Int, pageID: UUID) -> PageDiff {
        PageDiff(pageID: pageID, addedElements: [(index, e)])
    }

    // MARK: Make

    static func sameContent(_ a: Stroke, _ b: Stroke) -> Bool {
        a.id == b.id && a.kind == b.kind && a.color == b.color && a.width == b.width
            && a.points.count == b.points.count
    }

    /// O(n) theo số nét/phần tử. nil nếu hai trang giống nhau.
    public static func make(old: Page, new: Page) -> PageDiff? {
        var diff = PageDiff(pageID: new.id)

        // Strokes
        do {
            var oldIndex: [UUID: Int] = [:]
            oldIndex.reserveCapacity(old.strokes.count)
            for (i, s) in old.strokes.enumerated() { oldIndex[s.id] = i }
            var matched = [Bool](repeating: false, count: old.strokes.count)
            for (j, s) in new.strokes.enumerated() {
                if let i = oldIndex[s.id], sameContent(old.strokes[i], s) {
                    matched[i] = true
                } else {
                    diff.addedStrokes.append((j, s))
                }
            }
            for (i, s) in old.strokes.enumerated() where !matched[i] { diff.removedStrokes.append((i, s)) }
        }
        // Elements
        do {
            var oldIndex: [UUID: Int] = [:]
            oldIndex.reserveCapacity(old.elements.count)
            for (i, e) in old.elements.enumerated() { oldIndex[e.id] = i }
            var matched = [Bool](repeating: false, count: old.elements.count)
            for (j, e) in new.elements.enumerated() {
                if let i = oldIndex[e.id], old.elements[i] == e {
                    matched[i] = true
                } else {
                    diff.addedElements.append((j, e))
                }
            }
            for (i, e) in old.elements.enumerated() where !matched[i] { diff.removedElements.append((i, e)) }
        }
        let om = PageMeta(old), nm = PageMeta(new)
        if om != nm { diff.oldMeta = om; diff.newMeta = nm }
        return diff.isEmpty ? nil : diff
    }

    // MARK: Apply / revert

    /// Trang đang ở trạng thái "mới" → đưa về "cũ".
    public func revert(_ page: inout Page) {
        Self.transform(&page, remove: addedStrokes.map(\.stroke.id), insert: removedStrokes,
                       removeEl: addedElements.map(\.element.id), insertEl: removedElements)
        if let m = oldMeta { Self.setMeta(&page, m) }
    }

    /// Trang đang ở trạng thái "cũ" → đưa lên "mới".
    public func apply(_ page: inout Page) {
        Self.transform(&page, remove: removedStrokes.map(\.stroke.id), insert: addedStrokes,
                       removeEl: removedElements.map(\.element.id), insertEl: addedElements)
        if let m = newMeta { Self.setMeta(&page, m) }
    }

    private static func setMeta(_ page: inout Page, _ m: PageMeta) {
        page.background = m.background
        page.paperColor = m.paperColor
        page.size = m.size
    }

    /// Xoá theo id rồi chèn theo chỉ số tăng dần — dùng chung với replay của `journal.bin` (chỉ lưu id phần bị xoá).
    static func transform(_ page: inout Page,
                                  remove: [UUID], insert: [(index: Int, stroke: Stroke)],
                                  removeEl: [UUID], insertEl: [(index: Int, element: PageElement)]) {
        if !remove.isEmpty {
            if remove.count == 1 {
                let id = remove[0]
                // Thường là nét vừa thêm cuối trang.
                if let i = page.strokes.lastIndex(where: { $0.id == id }) { page.strokes.remove(at: i) }
            } else {
                let set = Set(remove)
                page.strokes.removeAll { set.contains($0.id) }
            }
        }
        for (idx, s) in insert.sorted(by: { $0.index < $1.index }) {
            page.strokes.insert(s, at: min(max(idx, 0), page.strokes.count))
        }
        if !removeEl.isEmpty {
            let set = Set(removeEl)
            page.elements.removeAll { set.contains($0.id) }
        }
        for (idx, e) in insertEl.sorted(by: { $0.index < $1.index }) {
            page.elements.insert(e, at: min(max(idx, 0), page.elements.count))
        }
    }
}
