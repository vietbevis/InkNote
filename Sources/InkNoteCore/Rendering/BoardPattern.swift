import CoreGraphics

/// Hoạ tiết giấy của bảng trắng, vẽ trong toạ độ VIEW (không nằm trong tile — tile trong suốt).
/// Khoảng cách nhân đôi tới khi ≥ 8 pt trên màn hình nên số chấm/đường luôn bị chặn theo kích thước view.
public enum BoardPattern {
    public static let minSpacing: CGFloat = 8

    /// Khoảng cách hoạ tiết trên màn hình (pt) cho khoảng cách gốc `base` (pt thế giới) ở độ phóng `zoom`.
    public static func spacing(base: CGFloat, zoom: CGFloat) -> CGFloat {
        let z = zoom.isFinite && zoom > 0 ? zoom : 1
        var s = max(base, 1) * z
        while s < minSpacing { s *= 2 }
        return s
    }

    /// Tô màu giấy rồi vẽ hoạ tiết phủ `viewRect`. Trả về số phần tử hoạ tiết đã vẽ.
    @discardableResult
    public static func draw(_ style: PaperStyle, color: RGBA, camera: Camera, viewRect: CGRect, in ctx: CGContext) -> Int {
        guard !viewRect.isNull, !viewRect.isInfinite, viewRect.width > 0, viewRect.height > 0 else { return 0 }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(color.cgColor)
        ctx.fill(viewRect)
        let z = camera.zoom
        let base: CGFloat
        switch style {
        case .blank: return 0
        case .lined, .cornell: base = 24
        case .grid, .dotted: base = 18
        }
        let s = spacing(base: base, zoom: z)
        let ws = s / z   // khoảng cách trong toạ độ thế giới, căn theo bội số của nó
        let world = camera.viewToWorld(viewRect)
        func firstView(_ wmin: CGFloat, _ off: CGFloat) -> CGFloat { ((floor(wmin / ws) + 1) * ws - off) * z }
        let x0 = firstView(world.minX, camera.offset.x), y0 = firstView(world.minY, camera.offset.y)
        var n = 0
        switch style {
        case .dotted:
            // Vẽ hàng chấm một lần vào ảnh (một dải), rồi chép dải đó cho từng hàng — nhanh hơn hàng chục nghìn ellipse.
            let r = min(3, max(0.6, s / 20))
            let px = devicePixelScale(ctx)
            let startX = x0 - s
            var cols = 0
            var xx = startX
            while xx < viewRect.maxX + s { cols += 1; xx += s }
            guard let strip = dotStrip(count: cols, spacing: s, radius: r, scale: px) else { return 0 }
            let pad = r + 1
            let stripRect = CGRect(x: snap(startX - pad, px), y: 0,
                                   width: CGFloat(strip.width) / px, height: CGFloat(strip.height) / px)
            var visibleCols = 0
            var x = x0
            while x < viewRect.maxX { visibleCols += 1; x += s }
            var y = y0
            while y < viewRect.maxY {
                ctx.draw(strip, in: stripRect.offsetBy(dx: 0, dy: snap(y - pad, px)))
                n += visibleCols
                y += s
            }
        case .grid:
            ctx.setLineWidth(0.6)
            ctx.setStrokeColor(CGColor(srgbRed: 0.55, green: 0.70, blue: 0.88, alpha: 0.4))
            var x = x0
            while x < viewRect.maxX {
                ctx.move(to: CGPoint(x: x, y: viewRect.minY)); ctx.addLine(to: CGPoint(x: x, y: viewRect.maxY))
                n += 1; x += s
            }
            var y = y0
            while y < viewRect.maxY {
                ctx.move(to: CGPoint(x: viewRect.minX, y: y)); ctx.addLine(to: CGPoint(x: viewRect.maxX, y: y))
                n += 1; y += s
            }
            ctx.strokePath()
        case .lined, .cornell:
            ctx.setLineWidth(0.6)
            ctx.setStrokeColor(CGColor(srgbRed: 0.55, green: 0.70, blue: 0.88, alpha: 0.6))
            var y = y0
            while y < viewRect.maxY {
                ctx.move(to: CGPoint(x: viewRect.minX, y: y)); ctx.addLine(to: CGPoint(x: viewRect.maxX, y: y))
                n += 1; y += s
            }
            ctx.strokePath()
        case .blank:
            break
        }
        return n
    }

    private static func devicePixelScale(_ ctx: CGContext) -> CGFloat {
        let m = ctx.ctm
        let px = max(hypot(m.a, m.b), hypot(m.c, m.d))
        return px.isFinite && px > 0 ? min(px, 8) : 1
    }

    private static func snap(_ v: CGFloat, _ px: CGFloat) -> CGFloat { (v * px).rounded() / px }

    /// Ảnh một hàng `count` chấm (bán kính `radius`, cách nhau `spacing` pt), chấm đầu ở x = radius + 1.
    private static func dotStrip(count: Int, spacing: CGFloat, radius r: CGFloat, scale px: CGFloat) -> CGImage? {
        let pad = r + 1
        let w = Int(((CGFloat(max(count, 1) - 1) * spacing + pad * 2) * px).rounded(.up))
        let h = Int((pad * 2 * px).rounded(.up))
        guard w > 0, h > 0, w < 1 << 15,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: px, y: px)
        c.setFillColor(CGColor(gray: 0.55, alpha: 0.7))
        for i in 0..<count {
            let cx = pad + CGFloat(i) * spacing
            c.addEllipse(in: CGRect(x: cx - r, y: pad - r, width: r * 2, height: r * 2))
        }
        c.fillPath()
        return c.makeImage()
    }
}
