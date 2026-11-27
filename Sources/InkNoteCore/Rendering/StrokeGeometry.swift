import AppKit

// MARK: - Stroke geometry

/// Hình học đã tính sẵn của một nét. Nét bút được chia thành các "bucket" theo độ dày
/// (theo lực nhấn) để vẽ bằng vài lệnh stroke thay vì hàng trăm lệnh.
/// Kiểu bút: nét đứt là MỘT path liền (`dash` chạy dọc cả nét); bút chì có `alpha` < 1 và `grain`.
public final class StrokeGeometry {
    public let buckets: [(width: CGFloat, path: CGPath)]
    /// Độ dài [nét, khoảng trống] (point trang) phần nhìn thấy của nét đứt; nil = nét liền.
    public let dash: [CGFloat]?
    /// Độ mờ của cả nét (vẽ qua transparency layer nên chỗ chồng đoạn không đậm hơn).
    public let alpha: CGFloat
    /// Hạt bút chì neo theo toạ độ trang (`PencilGrain`).
    public let grain: Bool
    /// Hộp bao phần mực (đã cộng nửa độ dày); chỉ cần cho nét có `alpha` < 1 / `grain`, còn lại là `.null`.
    public let bounds: CGRect

    public init(buckets: [(width: CGFloat, path: CGPath)], dash: [CGFloat]? = nil, alpha: CGFloat = 1,
                grain: Bool = false, bounds: CGRect = .null) {
        self.buckets = buckets
        self.dash = dash
        self.alpha = alpha
        self.grain = grain
        self.bounds = bounds
    }

    public static let cache: NSCache<NSUUID, StrokeGeometry> = {
        let c = NSCache<NSUUID, StrokeGeometry>()
        c.countLimit = 30_000
        return c
    }()

    /// `InkPoint.pressure` đã là hệ số độ dày (tính bằng PressureCurve lúc ghi nét).
    public static func pressureFactor(_ p: CGFloat) -> CGFloat { min(max(p, 0.2), 2.0) }

    // MARK: Style parameters (dùng chung cho nét đã chốt và `LiveStrokeBuilder`)

    public static let pencilAlpha: CGFloat = 0.85

    /// Nét đứt: `3w` nét, `2w` trống.
    public static func dashLengths(width w: CGFloat) -> [CGFloat] { [3 * w, 2 * w] }

    /// Ngòi bút máy nghiêng cố định 45° như cầm bút thật: `0.3 + 0.7 × |sin(θ − π/4)|`, θ là hướng đi của đoạn
    /// đo theo trục y hướng lên (như mắt nhìn). Trang có y hướng xuống, nên θ_mắt = −θ_trang.
    /// Kết quả: nét đi lên-phải (dọc theo ngòi) mảnh nhất, nét đi xuống-phải đậm nhất.
    public static func fountainFactor(dx: CGFloat, dy: CGFloat) -> CGFloat {
        let len = hypot(dx, dy)
        // θ_mắt = −θ_trang: sin(θ_mắt − π/4) = (−dy/len − dx/len) / √2
        let s = len > 1e-9 ? (dy + dx) / (len * 2.squareRoot()) : (0.5).squareRoot()
        return 0.3 + 0.7 * abs(s)
    }

    /// Hướng ngòi đo trên dây cung dài ít nhất chừng này (point trang) thay vì từng đoạn mẫu ngắn:
    /// chuột lấy mẫu theo lưới pixel nên hướng của đoạn 0,35 pt nhảy loạn; dây cung dài cho độ dày êm,
    /// giống nhau giữa nét đang vẽ (điểm thô) và nét đã chốt (điểm nội suy).
    static func fountainSpan(width: CGFloat) -> CGFloat { max(2, width) }

    /// Dời điểm neo tới điểm xa nhất vẫn còn cách `points[i]` ít nhất `span`; trả về hệ số ngòi của đoạn kết thúc ở `i`.
    /// Neo chỉ tiến (O(1) khấu hao mỗi điểm).
    static func fountainStep(_ points: [InkPoint], to i: Int, anchor: inout Int, span: CGFloat) -> CGFloat {
        let p = points[i]
        while anchor + 1 < i, hypot(p.x - points[anchor + 1].x, p.y - points[anchor + 1].y) >= span { anchor += 1 }
        let a = points[anchor]
        return fountainFactor(dx: p.x - a.x, dy: p.y - a.y)
    }

    static func bucketKey(_ w: CGFloat) -> Int { max(1, Int((w * 8).rounded())) }

    /// Thứ tự cố định (mảnh → dày): thứ tự duyệt `Dictionary` đổi theo từng instance, mà thứ tự vẽ các bucket
    /// đổi pixel ở chỗ chồng nhau (rõ nhất với bút chì trong transparency layer).
    static func sortedBuckets(_ dict: [Int: CGMutablePath]) -> [(width: CGFloat, path: CGPath)] {
        dict.sorted { $0.key < $1.key }.map { (width: CGFloat($0.key) / 8, path: $0.value as CGPath) }
    }

    static func dot(at p: InkPoint) -> CGMutablePath {
        let path = CGMutablePath()
        path.move(to: p.cg)
        path.addLine(to: CGPoint(x: p.x + 0.01, y: p.y))
        return path
    }

    // MARK: Build

    public static func geometry(for s: Stroke) -> StrokeGeometry {
        let key = s.id as NSUUID
        if let g = cache.object(forKey: key) { return g }
        let g = make(kind: s.kind, style: s.style, width: s.width, points: s.points)
        cache.setObject(g, forKey: key)
        return g
    }

    public static func make(kind: StrokeKind, style rawStyle: PenStyle, width: CGFloat,
                            points rawPoints: [InkPoint]) -> StrokeGeometry {
        let points = InkMath.interpolate(rawPoints)
        guard let first = points.first else { return StrokeGeometry(buckets: []) }
        let style: PenStyle = kind == .highlighter ? .ballpoint : rawStyle
        if kind == .highlighter || style == .dashed {
            let path = CGMutablePath()
            path.move(to: first.cg)
            if points.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y)) }
            for p in points.dropFirst() { path.addLine(to: p.cg) }
            return StrokeGeometry(buckets: [(width: width, path: path)],
                                  dash: style == .dashed ? dashLengths(width: width) : nil)
        }
        let pencil = style == .pencil
        var buckets: [(width: CGFloat, path: CGPath)]
        var maxW: CGFloat
        if points.count == 1 {
            maxW = width * pressureFactor(first.pressure)
            buckets = [(width: maxW, path: dot(at: first))]
        } else {
            var dict: [Int: CGMutablePath] = [:]
            var anchor = 0
            let span = fountainSpan(width: width)
            for i in 1..<points.count {
                let a = points[i - 1], b = points[i]
                var w = width * (pressureFactor(a.pressure) + pressureFactor(b.pressure)) / 2
                if style == .fountain { w *= fountainStep(points, to: i, anchor: &anchor, span: span) }
                let key = bucketKey(w)
                let path: CGMutablePath
                if let existing = dict[key] {
                    path = existing
                } else {
                    path = CGMutablePath()
                    dict[key] = path
                }
                path.move(to: a.cg)
                path.addLine(to: b.cg)
            }
            buckets = sortedBuckets(dict)
            maxW = buckets.map(\.width).max() ?? width
        }
        guard pencil else { return StrokeGeometry(buckets: buckets) }
        var minX = CGFloat.greatestFiniteMagnitude, minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let r = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -maxW / 2 - 1, dy: -maxW / 2 - 1)
        return StrokeGeometry(buckets: buckets, alpha: pencilAlpha, grain: true, bounds: r)
    }
}
