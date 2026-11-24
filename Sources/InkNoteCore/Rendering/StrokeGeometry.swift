import AppKit

// MARK: - Stroke geometry

/// Hình học đã tính sẵn của một nét. Nét bút được chia thành các "bucket" theo độ dày
/// (theo lực nhấn) để vẽ bằng vài lệnh stroke thay vì hàng trăm lệnh.
public final class StrokeGeometry {
    public let buckets: [(width: CGFloat, path: CGPath)]
    public init(buckets: [(width: CGFloat, path: CGPath)]) { self.buckets = buckets }

    public static let cache: NSCache<NSUUID, StrokeGeometry> = {
        let c = NSCache<NSUUID, StrokeGeometry>()
        c.countLimit = 30_000
        return c
    }()

    /// `InkPoint.pressure` đã là hệ số độ dày (tính bằng PressureCurve lúc ghi nét).
    public static func pressureFactor(_ p: CGFloat) -> CGFloat { min(max(p, 0.2), 2.0) }

    public static func geometry(for s: Stroke) -> StrokeGeometry {
        let key = s.id as NSUUID
        if let g = cache.object(forKey: key) { return g }
        let g = make(kind: s.kind, width: s.width, points: s.points)
        cache.setObject(g, forKey: key)
        return g
    }

    public static func make(kind: StrokeKind, width: CGFloat, points rawPoints: [InkPoint]) -> StrokeGeometry {
        let points = InkMath.interpolate(rawPoints)
        guard let first = points.first else { return StrokeGeometry(buckets: []) }
        switch kind {
        case .highlighter:
            let path = CGMutablePath()
            path.move(to: first.cg)
            if points.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y)) }
            for p in points.dropFirst() { path.addLine(to: p.cg) }
            return StrokeGeometry(buckets: [(width: width, path: path)])
        case .pen:
            if points.count == 1 {
                let path = CGMutablePath()
                path.move(to: first.cg)
                path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
                return StrokeGeometry(buckets: [(width: width * pressureFactor(first.pressure), path: path)])
            }
            var dict: [Int: CGMutablePath] = [:]
            for i in 1..<points.count {
                let a = points[i - 1], b = points[i]
                let w = width * (pressureFactor(a.pressure) + pressureFactor(b.pressure)) / 2
                let key = max(1, Int((w * 8).rounded()))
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
            let buckets: [(width: CGFloat, path: CGPath)] = dict.map { (width: CGFloat($0.key) / 8, path: $0.value as CGPath) }
            return StrokeGeometry(buckets: buckets)
        }
    }
}
