import Foundation

public struct ScreenDisplay: Equatable, Sendable {
    public var uuid: String
    public var frame: CGRect
    public init(uuid: String, frame: CGRect) { self.uuid = uuid; self.frame = frame }
}

public struct ScreenLayoutPlan: Equatable, Sendable {
    public var map: [String: UUID]
    public var connected: [String: UUID]
    public var newPages: [Page]
    public var resizes: [UUID: CGSize]

    public static func == (a: ScreenLayoutPlan, b: ScreenLayoutPlan) -> Bool {
        a.map == b.map && a.connected == b.connected && a.resizes == b.resizes
            && a.newPages.map(\.id) == b.newPages.map(\.id)
    }
}

public enum ScreenOverlayLayout {
    public static let clearPaper = RGBA(1, 1, 1, 0)

    /// Khoá theo thứ tự đầu vào. UUID trùng nhau được phân biệt bằng hậu tố `#hạng`
    /// (xếp theo `minX`, rồi `minY`).
    public static func keys(for displays: [ScreenDisplay]) -> [String] {
        var counts: [String: Int] = [:]
        for d in displays { counts[d.uuid, default: 0] += 1 }
        return displays.map { d in
            guard counts[d.uuid, default: 0] > 1 else { return d.uuid }
            let rank = displays.filter {
                $0.uuid == d.uuid
                    && ($0.frame.minX, $0.frame.minY) < (d.frame.minX, d.frame.minY)
            }.count
            return "\(d.uuid)#\(rank)"
        }
    }

    public static func transparentPage(size: CGSize) -> Page {
        Page(size: size, background: .paper(.blank), paperColor: clearPaper)
    }

    /// Không bao giờ xoá trang: khoá của màn hình đã rút ra vẫn nằm trong `map`.
    public static func plan(displays: [ScreenDisplay], map: [String: UUID], pages: [Page]) -> ScreenLayoutPlan {
        let sizes = Dictionary(pages.map { ($0.id, $0.size) }, uniquingKeysWith: { a, _ in a })
        var plan = ScreenLayoutPlan(map: map, connected: [:], newPages: [], resizes: [:])
        for (key, display) in zip(keys(for: displays), displays) {
            if let id = map[key], let size = sizes[id] {
                plan.connected[key] = id
                if size != display.frame.size { plan.resizes[id] = display.frame.size }
            } else {
                let page = transparentPage(size: display.frame.size)
                plan.newPages.append(page)
                plan.map[key] = page.id
                plan.connected[key] = page.id
            }
        }
        return plan
    }
}
