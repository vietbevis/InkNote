import AppKit

// MARK: - PDF

public enum PDFUtil {
    public static func displaySize(_ p: CGPDFPage) -> CGSize {
        let r = p.getBoxRect(.cropBox)
        let rot = ((Int(p.rotationAngle) % 360) + 360) % 360
        return (rot == 90 || rot == 270) ? CGSize(width: r.height, height: r.width) : r.size
    }

    /// Vẽ trang PDF (vector) vào context đang ở hệ toạ độ "lật" (gốc trên-trái).
    public static func draw(_ p: CGPDFPage, size: CGSize, in ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.concatenate(p.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        ctx.clip(to: p.getBoxRect(.cropBox))
        ctx.drawPDFPage(p)
        ctx.restoreGState()
    }

    /// Render trang PDF thành bitmap (dùng làm cache nền khi hiển thị).
    public static func bitmap(_ p: CGPDFPage, size: CGSize, scale: CGFloat) -> CGImage? {
        let w = max(1, Int((size.width * scale).rounded()))
        let h = max(1, Int((size.height * scale).rounded()))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: scale, y: scale)
        ctx.concatenate(p.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        ctx.clip(to: p.getBoxRect(.cropBox))
        ctx.drawPDFPage(p)
        return ctx.makeImage()
    }
}
