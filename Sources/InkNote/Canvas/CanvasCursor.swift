import AppKit

/// Con trỏ của canvas (bút/tẩy/chữ/tay) chỉ áp dụng ở chỗ canvas thực sự lộ ra.
/// Không dùng cursor rect: cursor rect phủ cả phần bị thanh công cụ/viên thu phóng SwiftUI nổi phía trên che,
/// nên rê lên thanh công cụ vẫn ra dấu thập. Thay vào đó hit-test cửa sổ ở mỗi lần di chuột.
extension NSView {
    enum CanvasHit { case canvas, child, other }

    /// Điểm (toạ độ cửa sổ) trúng chính view này, một view con của nó (vd. ô soạn chữ), hay thứ khác che phía trên.
    func canvasHit(atWindowPoint p: NSPoint) -> CanvasHit {
        guard let content = window?.contentView else { return .other }
        let q = content.superview?.convert(p, from: nil) ?? p
        guard let hit = content.hitTest(q) else { return .other }
        if hit === self { return .canvas }
        return hit.isDescendant(of: self) ? .child : .other
    }

    /// Đặt con trỏ công cụ nếu chuột đang ở trên canvas, mũi tên nếu bị chrome che; view con tự lo con trỏ của nó.
    @discardableResult
    func applyCanvasCursor(_ cursor: NSCursor, atWindowPoint p: NSPoint) -> CanvasHit {
        let hit = canvasHit(atWindowPoint: p)
        switch hit {
        case .canvas: cursor.set()
        case .other: NSCursor.arrow.set()
        case .child: break
        }
        return hit
    }

    /// Vị trí chuột hiện tại trong toạ độ cửa sổ (khi không có event, vd. đổi công cụ bằng phím).
    var currentMouseWindowPoint: NSPoint? { window?.mouseLocationOutsideOfEventStream }
}
