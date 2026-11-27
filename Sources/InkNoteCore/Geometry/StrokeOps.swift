import CoreGraphics
import Foundation

// MARK: - Geometry helpers

public enum StrokeOps {
    public static func distanceSq(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        var t: CGFloat = 0
        if len2 > 0 { t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) }
        let cx = a.x + t * dx - p.x, cy = a.y + t * dy - p.y
        return cx * cx + cy * cy
    }

    /// Tẩy cả nét: nét có bị chạm không?
    public static func hits(_ s: Stroke, samples: [CGPoint], radius r: CGFloat) -> Bool {
        let r2 = r * r
        let pts = s.points
        guard let f = pts.first else { return false }
        if pts.count == 1 { return samples.contains { distanceSq($0, f.cg, f.cg) <= r2 } }
        for i in 1..<pts.count {
            let a = pts[i - 1].cg, b = pts[i].cg
            for q in samples where distanceSq(q, a, b) <= r2 { return true }
        }
        return false
    }

    public static func densified(_ pts: [InkPoint], maxStep: CGFloat) -> [InkPoint] {
        guard pts.count > 1 else { return pts }
        var out: [InkPoint] = [pts[0]]
        out.reserveCapacity(pts.count)
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i]
            let d = hypot(b.x - a.x, b.y - a.y)
            let n = Int(d / maxStep)
            if n > 0 {
                for k in 1...n {
                    let t = CGFloat(k) / CGFloat(n + 1)
                    out.append(InkPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t,
                                        pressure: a.pressure + (b.pressure - a.pressure) * t))
                }
            }
            out.append(b)
        }
        return out
    }

    /// Tẩy từng phần: trả về các mảnh còn lại, hoặc nil nếu nét không bị chạm.
    public static func erase(_ s: Stroke, samples: [CGPoint], radius r: CGFloat) -> [Stroke]? {
        let pts = densified(s.points, maxStep: max(1.5, r / 3))
        let r2 = r * r
        var touched = false
        var pieces: [[InkPoint]] = []
        var cur: [InkPoint] = []
        for p in pts {
            let inside = samples.contains { q in
                let dx = q.x - p.x, dy = q.y - p.y
                return dx * dx + dy * dy <= r2
            }
            if inside {
                touched = true
                if cur.count > 1 { pieces.append(cur) }
                cur = []
            } else {
                cur.append(p)
            }
        }
        if cur.count > 1 { pieces.append(cur) }
        guard touched else { return nil }
        return pieces.map { Stroke(kind: s.kind, color: s.color, width: s.width, points: $0, style: s.style) }
    }

    /// Nét bút dạ quang gần như thẳng → nắn thành đoạn thẳng (dễ highlight dòng chữ).
    public static func straightenedIfNearlyStraight(_ pts: [InkPoint]) -> [InkPoint]? {
        guard pts.count > 2, let f = pts.first, var l = pts.last else { return nil }
        let len = hypot(l.x - f.x, l.y - f.y)
        guard len > 24 else { return nil }
        let tol = max(4, len * 0.06)
        for p in pts where sqrt(distanceSq(p.cg, f.cg, l.cg)) > tol { return nil }
        if abs(l.y - f.y) < len * 0.06 { l.y = f.y }          // gần nằm ngang → ngang hẳn
        else if abs(l.x - f.x) < len * 0.06 { l.x = f.x }     // gần thẳng đứng → đứng hẳn
        return [f, l]
    }
}
