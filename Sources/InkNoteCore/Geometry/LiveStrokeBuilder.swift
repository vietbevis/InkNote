import CoreGraphics
import Foundation

/// Hình học của nét đang vẽ, cập nhật tăng dần O(1) mỗi điểm (không nội suy Catmull-Rom khi đang vẽ;
/// làm mượt xảy ra một lần lúc kết thúc nét). Gom đoạn theo bucket độ dày giống `StrokeGeometry.make`.
public final class LiveStrokeBuilder {
    public let kind: StrokeKind
    public let width: CGFloat
    public private(set) var points: [InkPoint] = []

    private var paths: [Int: CGMutablePath] = [:]
    private var highlighterPath = CGMutablePath()
    private var minX = CGFloat.greatestFiniteMagnitude, minY = CGFloat.greatestFiniteMagnitude
    private var maxX = -CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude

    public init(kind: StrokeKind, width: CGFloat) {
        self.kind = kind
        self.width = width
    }

    /// Nửa độ dày lớn nhất có thể + lề khử răng cưa.
    private var pad: CGFloat { width * StrokeGeometry.pressureFactor(2) / 2 + 2 }

    /// Thêm điểm; trả về vùng cần vẽ lại cho đoạn mới (đã cộng lề độ dày).
    @discardableResult
    public func append(_ p: InkPoint) -> CGRect {
        let prev = points.last
        points.append(p)
        minX = min(minX, p.x); maxX = max(maxX, p.x)
        minY = min(minY, p.y); maxY = max(maxY, p.y)
        if let a = prev {
            switch kind {
            case .highlighter:
                highlighterPath.addLine(to: p.cg)
            case .pen:
                let w = width * (StrokeGeometry.pressureFactor(a.pressure) + StrokeGeometry.pressureFactor(p.pressure)) / 2
                let key = max(1, Int((w * 8).rounded()))
                let path: CGMutablePath
                if let e = paths[key] { path = e } else { path = CGMutablePath(); paths[key] = path }
                path.move(to: a.cg)
                path.addLine(to: p.cg)
            }
        } else if kind == .highlighter {
            highlighterPath.move(to: p.cg)
        }
        let r = CGRect(x: min(prev?.x ?? p.x, p.x), y: min(prev?.y ?? p.y, p.y),
                       width: abs((prev?.x ?? p.x) - p.x), height: abs((prev?.y ?? p.y) - p.y))
        return r.insetBy(dx: -pad, dy: -pad)
    }

    /// Hộp bao quanh mọi điểm, đã nới theo độ dày (mọi điểm nằm bên trong).
    public var bounds: CGRect {
        guard !points.isEmpty else { return .null }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -pad, dy: -pad)
    }

    /// Hình học để vẽ ngay (rẻ: chỉ gói lại các path đã dựng).
    public var geometry: StrokeGeometry {
        guard let first = points.first else { return StrokeGeometry(buckets: []) }
        if kind == .highlighter {
            if points.count == 1 {
                let dot = CGMutablePath()
                dot.move(to: first.cg)
                dot.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
                return StrokeGeometry(buckets: [(width: width, path: dot)])
            }
            return StrokeGeometry(buckets: [(width: width, path: highlighterPath)])
        }
        if points.count == 1 {
            let path = CGMutablePath()
            path.move(to: first.cg)
            path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
            return StrokeGeometry(buckets: [(width: width * StrokeGeometry.pressureFactor(first.pressure), path: path)])
        }
        return StrokeGeometry(buckets: paths.map { (width: CGFloat($0.key) / 8, path: $0.value as CGPath) })
    }
}
