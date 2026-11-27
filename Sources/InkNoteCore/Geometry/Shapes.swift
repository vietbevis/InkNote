import CoreGraphics
import Foundation

// MARK: - Loại hình

public enum ShapeKind: String, CaseIterable, Identifiable, Sendable {
    case line, arrow, rectangle, ellipse, triangle

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .line: return "Đường thẳng"
        case .arrow: return "Mũi tên"
        case .rectangle: return "Chữ nhật"
        case .ellipse: return "Elip"
        case .triangle: return "Tam giác"
        }
    }

    public var symbol: String {
        switch self {
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .triangle: return "triangle"
        }
    }
}

// MARK: - Hình học

public enum ShapeGeometry {
    static let ellipseSegments = 72

    /// Đường gấp khúc thô (chưa chia nhỏ). Hình kín lặp lại điểm đầu ở cuối.
    /// `constrained`: đường/mũi tên snap góc 45°; hình khác thành hình vuông/tròn/đều.
    public static func outline(_ kind: ShapeKind, from a: CGPoint, to b: CGPoint,
                               constrained: Bool, width: CGFloat) -> [CGPoint] {
        var end = b
        var dx = b.x - a.x, dy = b.y - a.y
        switch kind {
        case .line, .arrow:
            if constrained {
                let len = hypot(dx, dy)
                let step = CGFloat.pi / 4
                let ang = (atan2(dy, dx) / step).rounded() * step
                end = CGPoint(x: a.x + len * cos(ang), y: a.y + len * sin(ang))
            }
            if kind == .line { return [a, end] }
            return arrow(from: a, to: end, width: width)
        case .rectangle, .ellipse, .triangle:
            if constrained {
                let side = max(abs(dx), abs(dy))
                dx = dx < 0 ? -side : side
                dy = dy < 0 ? -side : side
            }
            let x0 = min(a.x, a.x + dx), x1 = max(a.x, a.x + dx)
            let y0 = min(a.y, a.y + dy), y1 = max(a.y, a.y + dy)
            switch kind {
            case .rectangle:
                return [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1),
                        CGPoint(x: x0, y: y1), CGPoint(x: x0, y: y0)]
            case .triangle:
                let apex = CGPoint(x: (x0 + x1) / 2, y: y0)
                return [apex, CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1), apex]
            default:
                return ellipseOutline(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
            }
        }
    }

    static func ellipseOutline(_ r: CGRect) -> [CGPoint] {
        let cx = r.midX, cy = r.midY, rx = r.width / 2, ry = r.height / 2
        var pts = (0..<ellipseSegments).map { i -> CGPoint in
            let t = 2 * CGFloat.pi * CGFloat(i) / CGFloat(ellipseSegments)
            return CGPoint(x: cx + rx * cos(t), y: cy + ry * sin(t))
        }
        pts.append(pts[0])
        return pts
    }

    /// [đuôi, mũi, cánh trái, mũi, cánh phải]; đầu mũi tên dài max(10, 3w+6), tối đa 40% thân, lệch 28°.
    static func arrow(from tail: CGPoint, to tip: CGPoint, width: CGFloat) -> [CGPoint] {
        let len = hypot(tip.x - tail.x, tip.y - tail.y)
        guard len > 0 else { return [tail, tip] }
        let head = min(max(10, 3 * width + 6), 0.4 * len)
        let back = atan2(tail.y - tip.y, tail.x - tip.x)
        let spread = 28 * CGFloat.pi / 180
        func wing(_ s: CGFloat) -> CGPoint {
            CGPoint(x: tip.x + head * cos(back + s), y: tip.y + head * sin(back + s))
        }
        return [tail, tip, wing(spread), tip, wing(-spread)]
    }

    /// Chia nhỏ để mọi khoảng cách ≤ spacing (InkMath.interpolate không bo góc); giữ nguyên mọi đỉnh, pressure = 1.
    public static func densified(_ pts: [CGPoint], spacing: CGFloat = 1.5) -> [InkPoint] {
        guard var prev = pts.first else { return [] }
        var out = [InkPoint(x: prev.x, y: prev.y, pressure: 1)]
        for p in pts.dropFirst() {
            let d = hypot(p.x - prev.x, p.y - prev.y)
            let n = max(1, Int((d / spacing).rounded(.up)))
            if n > 1 {
                for i in 1..<n {
                    let t = CGFloat(i) / CGFloat(n)
                    out.append(InkPoint(x: prev.x + (p.x - prev.x) * t, y: prev.y + (p.y - prev.y) * t, pressure: 1))
                }
            }
            out.append(InkPoint(x: p.x, y: p.y, pressure: 1))
            prev = p
        }
        return out
    }

    public static func stroke(_ kind: ShapeKind, from: CGPoint, to: CGPoint, constrained: Bool,
                              color: RGBA, width: CGFloat, style: PenStyle = .ballpoint) -> Stroke {
        let pts = densified(outline(kind, from: from, to: to, constrained: constrained, width: width))
        return Stroke(kind: .pen, color: color, width: width, points: pts, style: style)
    }
}

// MARK: - Nhận dạng

public enum RecognizedShape: Equatable {
    case line(CGPoint, CGPoint)
    /// Đa giác kín 3–4 đỉnh, không lặp điểm đầu.
    case polygon([CGPoint])
    case ellipse(CGRect)

    public var outline: [CGPoint] {
        switch self {
        case .line(let a, let b): return [a, b]
        case .polygon(let p): return p + (p.first.map { [$0] } ?? [])
        case .ellipse(let r): return ShapeGeometry.ellipseOutline(r)
        }
    }
}

public enum ShapeRecognizer {
    public static func recognize(_ pts: [InkPoint]) -> RecognizedShape? {
        guard pts.count >= 3 else { return nil }
        var minX = CGFloat.infinity, minY = CGFloat.infinity
        var maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for p in pts {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let diag = hypot(maxX - minX, maxY - minY)
        guard diag >= 16 else { return nil }

        if let l = StrokeOps.straightenedIfNearlyStraight(pts), l.count == 2 {
            // Đường lượn thấp (chữ nối) có chiều dài nét >> dây cung: không phải đường thẳng.
            var arcLen: CGFloat = 0
            for (a, b) in zip(pts, pts.dropFirst()) { arcLen += hypot(b.x - a.x, b.y - a.y) }
            let chord = hypot(l[1].x - l[0].x, l[1].y - l[0].y)
            if arcLen <= 1.25 * chord { return .line(l[0].cg, l[1].cg) }
        }

        let path = pts.map(\.cg)
        guard let first = path.first, let last = path.last,
              hypot(last.x - first.x, last.y - first.y) <= 0.2 * diag else { return nil }

        let eps = max(4, 0.04 * diag)
        let corners = closedCorners(path, epsilon: eps)
        // Đa giác chỉ nhận khi mọi điểm nằm sát cạnh của nó; vòng nhỏ (chữ "o", "0", "D") rơi xuống phép thử elip.
        let polygonFits = (corners.count == 3 || corners.count == 4) && hugsPolygon(path, corners)
        if polygonFits, corners.count == 3 { return .polygon(corners) }
        if polygonFits {
            if isAxisAligned(corners) {
                return .polygon([CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: minY),
                                 CGPoint(x: maxX, y: maxY), CGPoint(x: minX, y: maxY)])
            }
            return .polygon(corners)
        }

        // Elip: khớp theo tâm và bán kính của bbox.
        let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
        let rx = (maxX - minX) / 2, ry = (maxY - minY) / 2
        guard rx > 0, ry > 0 else { return nil }
        var sum: CGFloat = 0
        for p in path {
            let nx = (p.x - cx) / rx, ny = (p.y - cy) / ry
            sum += abs(sqrt(nx * nx + ny * ny) - 1)
        }
        guard sum / CGFloat(path.count) <= 0.12 else { return nil }
        if abs(rx - ry) <= 0.1 * max(rx, ry) {
            let r = (rx + ry) / 2
            return .ellipse(CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
        }
        return .ellipse(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
    }

    /// Mọi điểm cách cạnh đa giác gần nhất ≤ max(1.5, 9% chiều dài cạnh đó).
    private static func hugsPolygon(_ path: [CGPoint], _ c: [CGPoint]) -> Bool {
        for p in path {
            var ok = false
            for i in 0..<c.count {
                let a = c[i], b = c[(i + 1) % c.count]
                let d = sqrt(StrokeOps.distanceSq(p, a, b))
                if d <= max(1.5, 0.09 * hypot(b.x - a.x, b.y - a.y)) { ok = true; break }
            }
            if !ok { return false }
        }
        return true
    }

    /// Mọi cạnh lệch ≤ 10° so với ngang/dọc.
    private static func isAxisAligned(_ c: [CGPoint]) -> Bool {
        let tol = 10 * CGFloat.pi / 180
        for i in 0..<c.count {
            let a = c[i], b = c[(i + 1) % c.count]
            let ang = abs(atan2(b.y - a.y, b.x - a.x))          // 0...π
            let dev = min(ang, abs(ang - .pi / 2), abs(ang - .pi))
            if dev > tol { return false }
        }
        return true
    }

    /// Douglas–Peucker trên đường kín (neo tại điểm đầu và điểm xa nhất), rồi gộp đỉnh thừa.
    private static func closedCorners(_ path: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        let ring = path + [path[0]]
        var far = 0
        var best: CGFloat = -1
        for (i, p) in path.enumerated() {
            let d = hypot(p.x - path[0].x, p.y - path[0].y)
            if d > best { best = d; far = i }
        }
        guard far > 0 else { return [] }
        var keep = Set<Int>([0, far])
        func dp(_ lo: Int, _ hi: Int) {
            guard hi > lo + 1 else { return }
            var idx = -1
            var maxD: CGFloat = 0
            for i in (lo + 1)..<hi {
                let d = sqrt(StrokeOps.distanceSq(ring[i], ring[lo], ring[hi]))
                if d > maxD { maxD = d; idx = i }
            }
            if idx >= 0, maxD > epsilon {
                keep.insert(idx)
                dp(lo, idx); dp(idx, hi)
            }
        }
        dp(0, far)
        dp(far, ring.count - 1)
        var c = keep.sorted().map { ring[$0] }

        // Bỏ đỉnh gần như thẳng hàng với hai đỉnh kề, gộp đỉnh sát nhau.
        var changed = true
        while changed, c.count > 3 {
            changed = false
            var worst = -1
            var worstD = CGFloat.infinity
            for i in 0..<c.count {
                let prev = c[(i + c.count - 1) % c.count], next = c[(i + 1) % c.count]
                var d = sqrt(StrokeOps.distanceSq(c[i], prev, next))
                let near = min(hypot(c[i].x - prev.x, c[i].y - prev.y), hypot(c[i].x - next.x, c[i].y - next.y))
                if near < epsilon { d = min(d, near * 0.5) }
                if d < epsilon, d < worstD { worstD = d; worst = i }
            }
            if worst >= 0 { c.remove(at: worst); changed = true }
        }
        return c
    }
}
