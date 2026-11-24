import CoreGraphics
import Foundation

/// Camera của bảng trắng vô hạn. `offset` = điểm thế giới nằm ở góc trên-trái của view,
/// `zoom` = số point của view cho mỗi point thế giới (kẹp trong 0,05…8).
/// view = (world − offset) · zoom; world = offset + view / zoom.
public struct Camera: Codable, Equatable, Sendable {
    public static let minZoom: CGFloat = 0.05
    public static let maxZoom: CGFloat = 8

    public var offset: CGPoint
    public var zoom: CGFloat {
        didSet { zoom = Camera.clamp(zoom) }
    }

    public init(offset: CGPoint = .zero, zoom: CGFloat = 1) {
        self.offset = offset
        self.zoom = Camera.clamp(zoom)
    }

    public static func clamp(_ z: CGFloat) -> CGFloat {
        guard z.isFinite else { return 1 }
        return min(max(z, minZoom), maxZoom)
    }

    private enum CodingKeys: String, CodingKey { case offset, zoom }

    /// Giá trị hữu hạn: offset không hữu hạn → 0; zoom không hữu hạn → 1, ngoài miền → kẹp.
    public var sanitized: Camera {
        let o = (offset.x.isFinite && offset.y.isFinite) ? offset : .zero
        return Camera(offset: o, zoom: zoom)
    }

    public func encode(to encoder: Encoder) throws {
        let s = sanitized   // JSONEncoder ném lỗi với NaN/inf — không để camera làm hỏng lần lưu
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(s.offset, forKey: .offset)
        try c.encode(s.zoom, forKey: .zoom)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var o = try c.decode(CGPoint.self, forKey: .offset)
        if !o.x.isFinite || !o.y.isFinite { o = .zero }
        self.init(offset: o, zoom: try c.decode(CGFloat.self, forKey: .zoom))
    }

    public func viewToWorld(_ p: CGPoint) -> CGPoint {
        CGPoint(x: offset.x + p.x / zoom, y: offset.y + p.y / zoom)
    }

    public func worldToView(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - offset.x) * zoom, y: (p.y - offset.y) * zoom)
    }

    public func viewToWorld(_ r: CGRect) -> CGRect {
        CGRect(origin: viewToWorld(r.origin), size: CGSize(width: r.width / zoom, height: r.height / zoom))
    }

    public func worldToView(_ r: CGRect) -> CGRect {
        guard !r.isNull else { return .null }
        return CGRect(origin: worldToView(r.origin), size: CGSize(width: r.width * zoom, height: r.height * zoom))
    }

    public func visibleWorldRect(viewSize: CGSize) -> CGRect {
        CGRect(origin: offset, size: CGSize(width: viewSize.width / zoom, height: viewSize.height / zoom))
    }

    /// Phóng theo hệ số `f`, giữ nguyên điểm thế giới nằm dưới `viewPoint`.
    public mutating func zoom(by f: CGFloat, anchor viewPoint: CGPoint) {
        guard f.isFinite, f > 0 else { return }
        let w = viewToWorld(viewPoint)
        zoom = zoom * f
        offset = CGPoint(x: w.x - viewPoint.x / zoom, y: w.y - viewPoint.y / zoom)
    }

    /// Kéo nội dung theo `d` (point của view): điểm thế giới đang ở p sẽ nằm ở p + d.
    public mutating func pan(byViewDelta d: CGSize) {
        offset.x -= d.width / zoom
        offset.y -= d.height / zoom
    }

    /// Vừa khít `world` trong view (có lề `padding`), căn giữa. `topInset`: dải phía trên bị bảng công cụ nổi che.
    public mutating func fit(_ world: CGRect, viewSize: CGSize, padding: CGFloat = 48, topInset: CGFloat = 0) {
        guard !world.isNull, !world.isInfinite, viewSize.width > 0, viewSize.height > 0 else { return }
        let inset = min(max(topInset, 0), viewSize.height / 2)
        let aw = max(viewSize.width - padding * 2, 1), ah = max(viewSize.height - inset - padding * 2, 1)
        zoom = min(aw / max(world.width, 1), ah / max(world.height, 1))
        let centerY = inset + (viewSize.height - inset) / 2
        offset = CGPoint(x: world.midX - viewSize.width / 2 / zoom, y: world.midY - centerY / zoom)
    }

    /// Biến đổi thế giới → view.
    public var transform: CGAffineTransform {
        CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: -offset.x * zoom, ty: -offset.y * zoom)
    }
}

/// Camera lưu riêng trong `camera.json` của thư mục sổ (nhỏ, ghi nguyên tử) — kéo/zoom không đụng tới `notebook.json`.
public enum CameraFile {
    public static let name = "camera.json"

    /// nil nếu không có file hoặc file hỏng; giá trị được làm sạch.
    public static func read(from folder: URL) -> Camera? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
              let cam = try? JSONDecoder().decode(Camera.self, from: data) else { return nil }
        return cam.sanitized
    }

    public static func write(_ camera: Camera, to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(camera.sanitized).write(to: folder.appendingPathComponent(name), options: .atomic)
    }
}
