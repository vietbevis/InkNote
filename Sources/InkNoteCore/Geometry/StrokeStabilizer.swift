import CoreGraphics
import Foundation

/// Bộ ổn định nét theo thời gian thực: bộ lọc One Euro (Casiez et al.) chạy trên toạ độ màn hình.
/// Viết chậm thì lọc mạnh (khử run tay), viết nhanh thì gần như không trễ.
public struct StrokeStabilizer {
    public static let levels: ClosedRange<Int> = 0...10
    public static let defaultLevel = 3

    public static func clamp(_ level: Int) -> Int {
        min(max(level, levels.lowerBound), levels.upperBound)
    }

    /// "Tắt" / "Nhẹ" / "Vừa" / "Mạnh"
    public static func label(for level: Int) -> String {
        switch clamp(level) {
        case 0: return "Tắt"
        case 1...3: return "Nhẹ"
        case 4...6: return "Vừa"
        default: return "Mạnh"
        }
    }

    /// Bán kính Gaussian khi nhấc bút (đơn vị trang): mức 0 → 0.8 / viewScale, tăng dần, mức 10 → 4 / viewScale.
    public static func finishRadius(level: Int, viewScale: CGFloat) -> CGFloat {
        (0.8 + 0.32 * CGFloat(clamp(level))) / max(viewScale, 0.0001)
    }

    public let level: Int
    public var isOff: Bool { level == 0 }

    private let viewScale: CGFloat
    private let minCutoff: Double   // Hz
    private let beta: Double        // Hz mỗi px/s
    private static let derivativeCutoff = 1.0
    private static let fallbackDT = 1.0 / 200

    private var lastTime: TimeInterval
    private var prevRaw: CGPoint    // toạ độ màn hình
    private var filtered: CGPoint   // toạ độ màn hình
    private var velocity = CGPoint.zero
    private var hasVelocity = false

    public init(level: Int, viewScale: CGFloat, start: CGPoint, time: TimeInterval) {
        let l = Self.clamp(level)
        self.level = l
        self.viewScale = max(viewScale, 0.0001)
        let strength = Double(max(l, 1))
        minCutoff = 4.0 / strength
        beta = 0.3 / strength
        lastTime = time
        prevRaw = CGPoint(x: start.x * self.viewScale, y: start.y * self.viewScale)
        filtered = prevRaw
    }

    /// Vị trí đã lọc (đơn vị trang) cho một mẫu thô. Mức 0 trả nguyên `p`.
    public mutating func filter(_ p: CGPoint, time: TimeInterval) -> CGPoint {
        guard !isOff else { return p }
        let raw = CGPoint(x: p.x * viewScale, y: p.y * viewScale)
        var dt = time - lastTime
        if dt <= 0 { dt = Self.fallbackDT }
        lastTime = time

        let rawV = CGPoint(x: (raw.x - prevRaw.x) / CGFloat(dt), y: (raw.y - prevRaw.y) / CGFloat(dt))
        let ad = Self.alpha(cutoff: Self.derivativeCutoff, dt: dt)
        if hasVelocity {
            velocity.x += CGFloat(ad) * (rawV.x - velocity.x)
            velocity.y += CGFloat(ad) * (rawV.y - velocity.y)
        } else {
            velocity = rawV   // mẫu đầu: gieo vận tốc thô thay vì làm mượt từ 0
            hasVelocity = true
        }

        let speed = Double(hypot(velocity.x, velocity.y))
        let a = Self.alpha(cutoff: minCutoff + beta * speed, dt: dt)
        filtered.x += CGFloat(a) * (raw.x - filtered.x)
        filtered.y += CGFloat(a) * (raw.y - filtered.y)
        prevRaw = raw
        return CGPoint(x: filtered.x / viewScale, y: filtered.y / viewScale)
    }

    private static func alpha(cutoff: Double, dt: Double) -> Double {
        1 / (1 + 1 / (2 * .pi * cutoff * dt))
    }
}
