import AppKit
import InkNoteCore

/// Con trỏ khi rê lên ô phóng ở góc: mũi tên đổi cỡ theo góc (macOS 15+), dấu thập ở macOS 14.
enum ScaleCursor {
    static func cursor(for corner: CanvasInteraction.Corner) -> NSCursor {
        if #available(macOS 15.0, *) {
            let pos: NSCursor.FrameResizePosition
            switch corner {
            case .topLeft: pos = .topLeft
            case .topRight: pos = .topRight
            case .bottomLeft: pos = .bottomLeft
            case .bottomRight: pos = .bottomRight
            }
            return NSCursor.frameResize(position: pos, directions: .all)
        }
        return .crosshair
    }
}

/// Nhãn phần trăm khi đang phóng: viên thuốc bo tròn, cách góc đang kéo 8 pt màn hình, luôn nằm trong vùng nhìn thấy.
/// `ctx` ở toạ độ trang/thế giới (view lật), `zoom` = point màn hình trên một đơn vị đó.
@MainActor
enum ScaleLabel {
    static func draw(interaction: CanvasInteraction, displayBounds b: CGRect, in ctx: CGContext, zoom z: CGFloat, visible: CGRect) {
        guard let corner = interaction.draggedCorner, let s = interaction.selectionScale else { return }
        let text = "\(Int((s.factor * 100).rounded()))%"
        let font = NSFont.systemFont(ofSize: 11 / z, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let str = NSAttributedString(string: text, attributes: attrs)
        let ts = str.size()
        let padX = 7 / z, padY = 3 / z
        let size = CGSize(width: ts.width + padX * 2, height: ts.height + padY * 2)
        let gap = 8 / z
        let c = CanvasInteraction.corner(corner, of: b)
        var o = CGPoint(x: c.x, y: c.y)
        switch corner {
        case .topLeft: o = CGPoint(x: c.x - gap - size.width, y: c.y - gap - size.height)
        case .topRight: o = CGPoint(x: c.x + gap, y: c.y - gap - size.height)
        case .bottomLeft: o = CGPoint(x: c.x - gap - size.width, y: c.y + gap)
        case .bottomRight: o = CGPoint(x: c.x + gap, y: c.y + gap)
        }
        let m = 4 / z
        let vis = visible.insetBy(dx: m, dy: m)
        if vis.width > size.width { o.x = min(max(o.x, vis.minX), vis.maxX - size.width) }
        if vis.height > size.height { o.y = min(max(o.y, vis.minY), vis.maxY - size.height) }
        let pill = CGRect(origin: o, size: size)
        ctx.saveGState()
        ctx.setFillColor(Theme.NS.accent.cgColor)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: size.height / 2, cornerHeight: size.height / 2, transform: nil))
        ctx.fillPath()
        ctx.restoreGState()
        NSGraphicsContext.saveGraphicsState()
        str.draw(at: CGPoint(x: pill.minX + padX, y: pill.minY + padY))
        NSGraphicsContext.restoreGraphicsState()
    }
}
