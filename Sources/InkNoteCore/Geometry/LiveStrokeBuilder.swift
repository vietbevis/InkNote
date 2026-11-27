import CoreGraphics
import Foundation

/// Hình học của nét đang vẽ, cập nhật tăng dần O(1) mỗi điểm (không nội suy Catmull-Rom khi đang vẽ;
/// làm mượt xảy ra một lần lúc kết thúc nét). Dùng đúng quy tắc của `StrokeGeometry.make` cho từng kiểu bút:
/// bucket độ dày (bi, chì, máy — bút máy đo hướng trên cùng dây cung), một path liền + dash (nét đứt),
/// alpha + hạt neo theo trang (chì) → nét tạm trùng nét đã chốt.
public final class LiveStrokeBuilder {
    public let kind: StrokeKind
    public let width: CGFloat
    /// Kiểu bút; bút dạ quang luôn `.ballpoint`.
    public let style: PenStyle
    public private(set) var points: [InkPoint] = []

    private var paths: [Int: CGMutablePath] = [:]
    /// Path liền của bút dạ quang và nét đứt.
    private var linePath = CGMutablePath()
    private var fountainAnchor = 0
    private var minX = CGFloat.greatestFiniteMagnitude, minY = CGFloat.greatestFiniteMagnitude
    private var maxX = -CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude

    public init(kind: StrokeKind, width: CGFloat, style: PenStyle = .ballpoint) {
        self.kind = kind
        self.width = width
        self.style = kind == .highlighter ? .ballpoint : style
    }

    private var isLine: Bool { kind == .highlighter || style == .dashed }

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
            if isLine {
                linePath.addLine(to: p.cg)
            } else {
                var w = width * (StrokeGeometry.pressureFactor(a.pressure) + StrokeGeometry.pressureFactor(p.pressure)) / 2
                if style == .fountain {
                    w *= StrokeGeometry.fountainStep(points, to: points.count - 1, anchor: &fountainAnchor,
                                                     span: StrokeGeometry.fountainSpan(width: width))
                }
                let key = StrokeGeometry.bucketKey(w)
                let path: CGMutablePath
                if let e = paths[key] { path = e } else { path = CGMutablePath(); paths[key] = path }
                path.move(to: a.cg)
                path.addLine(to: p.cg)
            }
        } else if isLine {
            linePath.move(to: p.cg)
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
        if isLine {
            let dash = style == .dashed ? StrokeGeometry.dashLengths(width: width) : nil
            let path = points.count == 1 ? StrokeGeometry.dot(at: first) : linePath
            return StrokeGeometry(buckets: [(width: width, path: path)], dash: dash)
        }
        let buckets: [(width: CGFloat, path: CGPath)] = points.count == 1
            ? [(width: width * StrokeGeometry.pressureFactor(first.pressure), path: StrokeGeometry.dot(at: first))]
            : StrokeGeometry.sortedBuckets(paths)
        guard style == .pencil else { return StrokeGeometry(buckets: buckets) }
        return StrokeGeometry(buckets: buckets, alpha: StrokeGeometry.pencilAlpha, grain: true, bounds: bounds)
    }
}
