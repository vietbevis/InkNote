import CoreGraphics
import Foundation

/// Độ gấp của một yêu cầu tile bảng trắng (giá trị nhỏ = gấp hơn). Kho tile ánh xạ sang `Operation.queuePriority`.
public enum TilePriority: Int, Comparable, Sendable, CaseIterable {
    /// Ô đang thấy (cấp mịn), hoặc tile nền thô phủ phần đang thấy.
    case visible = 0
    /// Nền thô (cấp thấp hơn): rẻ, phủ vùng rộng — vùng vừa lộ ra ít nhất có ảnh mờ thay vì giấy trắng.
    case backdrop = 1
    /// Lề phía trước theo hướng đang pan (gồm phần nhìn trước theo vận tốc).
    case ahead = 2
    /// Lề còn lại quanh khung nhìn.
    case margin = 3

    public static func < (a: TilePriority, b: TilePriority) -> Bool { a.rawValue < b.rawValue }
}

public struct TileRequest: Hashable, Sendable, CustomStringConvertible {
    public let key: TileKey
    public let priority: TilePriority
    public init(_ key: TileKey, _ priority: TilePriority) { self.key = key; self.priority = priority }
    public var description: String { "\(key):\(priority)" }
}

/// Kế hoạch tile cho một khung nhìn: danh sách xin render theo thứ tự ưu tiên + tập tile được giữ trong cache.
public struct TilePlan: Sendable {
    public var requests: [TileRequest] = []
    /// Giữ trong cache (gồm mọi tile được xin, vùng giữ cấp mịn, vùng giữ nền thô).
    public var retain: Set<TileKey> = []
    public var fineLevel: Int
    /// nil = không có nền thô (cấp mịn đã là cấp thấp nhất).
    public var backdropLevel: Int?

    public var keys: [TileKey] { requests.map(\.key) }
    public func keys(_ p: TilePriority) -> [TileKey] { requests.filter { $0.priority == p }.map(\.key) }
}

/// Lập kế hoạch tile cho bảng trắng: khung nhìn + lề render trước (lệch theo hướng pan) ở cấp mịn,
/// cộng một lớp nền thô (cấp mịn − 2 ≈ 1/16 số pixel) phủ vùng rộng hơn — pan nhanh hay thu nhỏ đột ngột
/// thì phần vừa lộ ra vẫn có ảnh mờ thay vì giấy trắng. Hàm thuần, không phụ thuộc view.
public enum TilePlanner {
    public struct Config: Sendable {
        /// Lề render trước mỗi phía, theo phần khung nhìn.
        public var marginFraction: CGFloat = 0.5
        /// Lề tối thiểu mỗi phía (số tile cấp mịn).
        public var minMarginTiles: CGFloat = 1.5
        /// Nhìn trước theo vận tốc pan (giây).
        public var lookAhead: CGFloat = 0.25
        /// Nhìn trước tối đa (số khung nhìn) — vận tốc lớn bất thường không kéo kế hoạch đi quá xa.
        public var maxLookAheadViewports: CGFloat = 1
        /// Nền thô thấp hơn cấp mịn bao nhiêu cấp.
        public var backdropLevelDrop = 2
        /// Vùng nền thô: khung nhìn mở rộng thêm bấy nhiêu khung nhìn mỗi phía (cộng phần nhìn trước).
        public var backdropMarginViewports: CGFloat = 1
        /// Vùng giữ cấp mịn mỗi phía (khung nhìn) — pan qua lại không phải render lại.
        public var retainMarginViewports: CGFloat = 1
        /// Vùng giữ nền thô mỗi phía (khung nhìn), rộng hơn vùng xin để không xoá/xin lại liên tục ở rìa.
        public var backdropRetainViewports: CGFloat = 2
        /// Khung nhìn cần nhiều tile cấp mịn hơn ngưỡng này (đang thu nhỏ, chờ đổi cấp) → không xin cấp mịn.
        public var visibleCap = 400
        /// Tổng số tile cấp mịn được xin (khung nhìn + lề) — lề bị cắt bớt cho vừa (giữ cache không quá tải).
        public var fineBudget = 400
        /// Số tile nền thô tối đa được xin; nhiều hơn thì cắt theo thứ tự ưu tiên.
        public var backdropCap = 64
        /// Số tile tối đa của mỗi vùng giữ; vượt thì chỉ giữ tile được xin.
        public var retainCap = 1600

        public init() {}
    }

    /// - Parameters:
    ///   - visible: vùng thế giới đang thấy.
    ///   - level: cấp tile mịn đang dùng.
    ///   - idealLevel: cấp hợp với độ phóng hiện tại (khác `level` khi đang phóng/thu chưa yên). Nền thô lấy
    ///     theo cấp thấp hơn trong hai cấp → thu nhỏ nhanh vẫn có nền đủ rộng mà rẻ.
    ///   - velocity: vận tốc khung nhìn trong thế giới (pt/s), (0, 0) khi đứng yên.
    public static func plan(visible: CGRect, level: Int, idealLevel: Int? = nil, velocity: CGVector = .zero,
                            config c: Config = Config()) -> TilePlan {
        var plan = TilePlan(fineLevel: level, backdropLevel: nil)
        guard !visible.isNull, !visible.isInfinite, visible.width > 0, visible.height > 0,
              visible.width.isFinite, visible.height.isFinite else { return plan }
        let ts = TileMath.tileWorldSize(level: level)
        let shift = lookAheadShift(velocity: velocity, visible: visible, config: c)
        let ahead = aheadRect(visible: visible, shift: shift, margin: margin(visible: visible, tile: ts, config: c))
        let focus = CGPoint(x: visible.midX + shift.dx / 2, y: visible.midY + shift.dy / 2)
        let center = CGPoint(x: visible.midX, y: visible.midY)

        // Cấp mịn: khung nhìn (từ giữa ra, lệch về phía trước), rồi lề phía trước, rồi lề còn lại.
        var fine: [TileRequest] = []
        var seen = Set<TileKey>()
        let visibleKeys = TileMath.tiles(covering: visible, level: level)
        let fineOK = !visibleKeys.isEmpty && visibleKeys.count <= c.visibleCap
        if fineOK {
            for k in sorted(visibleKeys, by: { (dist(TileMath.worldRect(of: $0), to: focus), 0) }) {
                fine.append(TileRequest(k, .visible)); seen.insert(k)
            }
            let m = margin(visible: visible, tile: ts, config: c)
            let marginRect = visible.insetBy(dx: -m.width, dy: -m.height)
            let budget = max(c.fineBudget, fine.count)
            for (region, p) in [(ahead, TilePriority.ahead), (marginRect, .margin)] {
                guard let region else { continue }
                let ks = TileMath.tiles(covering: region, level: level).filter { !seen.contains($0) }
                for k in sorted(ks, by: { r in (gap(TileMath.worldRect(of: r), visible), dist(TileMath.worldRect(of: r), to: center)) })
                where fine.count < budget {
                    fine.append(TileRequest(k, p)); seen.insert(k)
                }
            }
        }

        // Nền thô: tile giao khung nhìn được xếp gấp như ô đang thấy (một tile phủ 16 ô mịn).
        var backdrop: [TileRequest] = []
        var backdropRetain: [TileKey] = []
        let bl = max(TileMath.minLevel, min(level, idealLevel ?? level) - c.backdropLevelDrop)
        if bl < level {
            let bm = c.backdropMarginViewports
            var region = visible.insetBy(dx: -visible.width * bm, dy: -visible.height * bm)
            if let ahead { region = region.union(ahead) }
            let ks = TileMath.tiles(covering: region, level: bl)
            if !ks.isEmpty {
                plan.backdropLevel = bl
                let ordered = sorted(ks, by: { r in
                    let wr = TileMath.worldRect(of: r)
                    return (wr.intersects(visible) ? 0 : 1, dist(wr, to: focus))
                })
                for k in ordered.prefix(c.backdropCap) {
                    backdrop.append(TileRequest(k, TileMath.worldRect(of: k).intersects(visible) ? .visible : .backdrop))
                }
                let rr = c.backdropRetainViewports
                var keepRegion = visible.insetBy(dx: -visible.width * rr, dy: -visible.height * rr)
                if let ahead { keepRegion = keepRegion.union(ahead) }
                let keep = TileMath.tiles(covering: keepRegion, level: bl)
                if keep.count <= c.retainCap { backdropRetain = keep }
            }
        }

        // Thứ tự: nền thô đang thấy → ô mịn đang thấy → nền thô còn lại → lề phía trước → lề còn lại.
        plan.requests = backdrop.filter { $0.priority == .visible } + fine.filter { $0.priority == .visible }
            + backdrop.filter { $0.priority == .backdrop } + fine.filter { $0.priority != .visible }
        var retain = Set(plan.requests.map(\.key))
        if fineOK {
            let rm = c.retainMarginViewports
            var keepRegion = visible.insetBy(dx: -visible.width * rm, dy: -visible.height * rm)
            if let ahead { keepRegion = keepRegion.union(ahead) }
            let keep = TileMath.tiles(covering: keepRegion, level: level)
            if keep.count <= c.retainCap { retain.formUnion(keep) }
        }
        retain.formUnion(backdropRetain)
        plan.retain = retain
        return plan
    }

    /// Lề mỗi phía (thế giới): phần khung nhìn, ít nhất `minMarginTiles` tile.
    static func margin(visible: CGRect, tile ts: CGFloat, config c: Config) -> CGSize {
        CGSize(width: max(visible.width * c.marginFraction, ts * c.minMarginTiles),
               height: max(visible.height * c.marginFraction, ts * c.minMarginTiles))
    }

    /// Quãng nhìn trước = vận tốc × `lookAhead`, mỗi trục kẹp trong `maxLookAheadViewports` khung nhìn.
    static func lookAheadShift(velocity v: CGVector, visible: CGRect, config c: Config) -> CGVector {
        guard v.dx.isFinite, v.dy.isFinite else { return .zero }
        let mx = visible.width * c.maxLookAheadViewports, my = visible.height * c.maxLookAheadViewports
        return CGVector(dx: min(max(v.dx * c.lookAhead, -mx), mx), dy: min(max(v.dy * c.lookAhead, -my), my))
    }

    /// Vùng phía trước: khung nhìn kéo dài theo hướng chuyển động thêm (lề + quãng nhìn trước) trên mỗi trục
    /// đang chuyển động. nil khi đứng yên (dưới ~1 tile/s thì coi như yên).
    static func aheadRect(visible: CGRect, shift: CGVector, margin m: CGSize) -> CGRect? {
        let eps: CGFloat = 0.5
        guard abs(shift.dx) > eps || abs(shift.dy) > eps else { return nil }
        var r = visible
        if abs(shift.dx) > eps {
            let ex = m.width + abs(shift.dx)
            if shift.dx < 0 { r.origin.x -= ex }
            r.size.width += ex
        }
        if abs(shift.dy) > eps {
            let ey = m.height + abs(shift.dy)
            if shift.dy < 0 { r.origin.y -= ey }
            r.size.height += ey
        }
        return r
    }

    /// Khoảng cách từ tâm `r` tới `p`.
    static func dist(_ r: CGRect, to p: CGPoint) -> CGFloat { hypot(r.midX - p.x, r.midY - p.y) }

    /// Khoảng hở giữa hai hình chữ nhật (0 nếu giao nhau).
    static func gap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let dx = max(0, max(a.minX - b.maxX, b.minX - a.maxX))
        let dy = max(0, max(a.minY - b.maxY, b.minY - a.maxY))
        return hypot(dx, dy)
    }

    /// Sắp theo khoá (so sánh từ điển); cùng khoá thì giữ thứ tự hàng của `tiles(covering:)` (ổn định, tất định).
    private static func sorted(_ keys: [TileKey], by f: (TileKey) -> (CGFloat, CGFloat)) -> [TileKey] {
        keys.enumerated().map { ($0.element, f($0.element), $0.offset) }
            .sorted { ($0.1.0, $0.1.1, $0.2) < ($1.1.0, $1.1.1, $1.2) }.map(\.0)
    }
}

/// Ước lượng vận tốc pan (thế giới, pt/s) từ các bước dời camera: trung bình trượt theo thời gian
/// (hằng số `smoothing` giây), về 0 khi không có bước nào trong `idleAfter` giây.
public struct PanVelocityTracker: Sendable {
    public var smoothing: TimeInterval = 0.05
    public var idleAfter: TimeInterval = 0.12
    private var v = CGVector.zero
    private var last: TimeInterval?

    public init() {}

    /// Khung nhìn dời `delta` (thế giới) tại thời điểm `t` (giây, đơn điệu).
    public mutating func add(_ delta: CGVector, at t: TimeInterval) {
        defer { last = t }
        guard let last, t > last else { return }   // bước đầu tiên chỉ đặt mốc thời gian
        let dt = t - last
        let inst = CGVector(dx: delta.dx / dt, dy: delta.dy / dt)
        guard inst.dx.isFinite, inst.dy.isFinite else { return }
        if dt > idleAfter { v = .zero; return }      // sau một quãng nghỉ: bắt đầu lại từ 0
        let a = CGFloat(1 - exp(-dt / max(smoothing, 1e-3)))
        v = CGVector(dx: v.dx + (inst.dx - v.dx) * a, dy: v.dy + (inst.dy - v.dy) * a)
    }

    public func velocity(at t: TimeInterval) -> CGVector {
        guard let last, t - last <= idleAfter else { return .zero }
        return v
    }

    public mutating func reset() { v = .zero; last = nil }
}
