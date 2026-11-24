import CoreGraphics
import Foundation

// Một số thuật toán dưới đây được chuyển thể từ Scarlability (MIT License,
// https://github.com/scarletthejiaqi/scarlability): làm mượt Gaussian theo độ dài cung,
// đường cong lực nhấn và nội suy Catmull-Rom hướng tâm.

/// Lực nhấn của bút (0…1) → hệ số độ dày nét. Lưu trực tiếp hệ số này vào `InkPoint.pressure`.
public struct PressureCurve {
    public init() {}
    /// 0 = lực nhấn không ảnh hưởng, 1 = ảnh hưởng mạnh nhất.
    public var sensitivity: Double = 0.5
    public var maxSwing: Double = 0.7
    public var thinSwing: Double = 0.7
    /// < 1: nhấn nhẹ vẫn ra nét đủ đậm.
    public var exponent: Double = 0.8
    /// Viết tay hiếm khi nhấn tới mức tối đa của bút → coi 0.55 là "nhấn chắc".
    public static let firmForce = 0.55

    public func widthFactor(forPressure force: Double) -> CGFloat {
        let p = min(max(force / Self.firmForce, 0), 1)
        let curved = pow(p, exponent)
        let s = min(max(sensitivity, 0), 1)
        let thinnest = 1 - thinSwing * s, thickest = 1 + maxSwing * s
        return CGFloat(thinnest + (thickest - thinnest) * curved)
    }
}

public enum InkMath {
    /// Làm mượt vị trí: mỗi điểm = trung bình có trọng số Gaussian của các điểm lân cận theo
    /// độ dài cung → viết nhanh/chậm được làm mượt như nhau; hai đầu nét giữ nguyên vị trí.
    public static func smooth(_ points: [InkPoint], radius: CGFloat) -> [InkPoint] {
        let n = points.count
        guard n > 2, radius > 0 else { return points }
        let reach: CGFloat = 2.5
        var arc = [CGFloat](repeating: 0, count: n)
        for i in 1..<n {
            arc[i] = arc[i - 1] + hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
        }
        let total = arc[n - 1]
        var out = points
        for i in 0..<n {
            let sigma = min(radius, min(arc[i], total - arc[i]) / reach)
            guard sigma > 1e-3 else { continue }
            let window = reach * sigma
            var x: CGFloat = 0, y: CGFloat = 0, wsum: CGFloat = 0
            var j = i
            while j >= 0, arc[i] - arc[j] <= window {
                let d = arc[j] - arc[i]
                let w = exp(-d * d / (2 * sigma * sigma))
                x += w * points[j].x; y += w * points[j].y; wsum += w
                j -= 1
            }
            j = i + 1
            while j < n, arc[j] - arc[i] <= window {
                let d = arc[j] - arc[i]
                let w = exp(-d * d / (2 * sigma * sigma))
                x += w * points[j].x; y += w * points[j].y; wsum += w
                j += 1
            }
            out[i].x = x / wsum
            out[i].y = y / wsum
        }
        return out
    }

    /// Chèn thêm điểm dọc spline Catmull-Rom hướng tâm để nét viết nhanh vẫn cong mượt.
    public static func interpolate(_ points: [InkPoint], maxSegment: CGFloat = 1.5, maxSubdivisions: Int = 24) -> [InkPoint] {
        guard points.count > 2 else { return points }
        var result: [InkPoint] = [points[0]]
        result.reserveCapacity(points.count * 2)
        for i in 0..<(points.count - 1) {
            let p1 = points[i], p2 = points[i + 1]
            let len = hypot(p2.x - p1.x, p2.y - p1.y)
            let steps = min(maxSubdivisions, Int((len / maxSegment).rounded(.up)))
            if steps > 1 {
                let p0 = i > 0 ? points[i - 1].cg : reflect(p2.cg, across: p1.cg)
                let p3 = i + 2 < points.count ? points[i + 2].cg : reflect(p1.cg, across: p2.cg)
                for step in 1..<steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    let c = catmullRom(p0, p1.cg, p2.cg, p3, t: t)
                    result.append(InkPoint(x: c.x, y: c.y, pressure: p1.pressure + (p2.pressure - p1.pressure) * t))
                }
            }
            result.append(p2)
        }
        return result
    }

    private static func reflect(_ p: CGPoint, across c: CGPoint) -> CGPoint {
        CGPoint(x: 2 * c.x - p.x, y: 2 * c.y - p.y)
    }

    /// Barry–Goldman cho một đoạn Catmull-Rom hướng tâm giữa p1 và p2.
    private static func catmullRom(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, t: CGFloat) -> CGPoint {
        func knot(_ a: CGPoint, _ b: CGPoint) -> CGFloat { max(hypot(b.x - a.x, b.y - a.y).squareRoot(), 1e-4) }
        let t0: CGFloat = 0
        let t1 = t0 + knot(p0, p1)
        let t2 = t1 + knot(p1, p2)
        let t3 = t2 + knot(p2, p3)
        let u = t1 + (t2 - t1) * t
        func lerp(_ a: CGPoint, _ b: CGPoint, _ ta: CGFloat, _ tb: CGFloat) -> CGPoint {
            let w = (u - ta) / (tb - ta)
            return CGPoint(x: a.x + (b.x - a.x) * w, y: a.y + (b.y - a.y) * w)
        }
        let a1 = lerp(p0, p1, t0, t1)
        let a2 = lerp(p1, p2, t1, t2)
        let a3 = lerp(p2, p3, t2, t3)
        let b1 = lerp(a1, a2, t0, t2)
        let b2 = lerp(a2, a3, t1, t3)
        return lerp(b1, b2, t1, t2)
    }
}
