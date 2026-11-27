import Foundation
import CoreGraphics

/// Nét minh hoạ cho từng kiểu bút (menu "Kiểu nét"): một đường lượn S dốc (độ dốc tới ~50°, để ngòi bút máy thấy rõ nét mảnh / đậm), vẽ bằng chính `PageRenderer`
/// nên giống hệt nét thật của kiểu đó. Đen đặc trên nền trong suốt (ảnh template, hệ thống tự nhuộm màu).
public enum PenStyleSample {
    /// Kích thước ảnh theo point.
    public static let size = CGSize(width: 76, height: 22)
    /// Độ dày đại diện: đủ lớn để thấy gạch (3w nét, 2w trống) và hạt bút chì.
    public static let width: CGFloat = 2.8

    /// Id cố định riêng từng kiểu (bộ nhớ đệm hình học của renderer khoá theo id nét).
    private static func id(for style: PenStyle) -> UUID {
        let i = PenStyle.allCases.firstIndex(of: style) ?? 0
        return UUID(uuidString: "5A3F1E00-0000-4000-8000-00000000000\(i)")!
    }

    /// Ảnh bút yêu thích: cao hơn một chút để nét dày vẫn nằm gọn.
    public static let presetSize = CGSize(width: 76, height: 28)
    /// Độ dày tối đa được vẽ trong ảnh bút yêu thích.
    public static let presetMaxWidth: CGFloat = 7.5

    public static func stroke(for style: PenStyle) -> Stroke {
        stroke(style: style, color: RGBA(0, 0, 0, 1), width: width, size: size, id: id(for: style))
    }

    static func stroke(style: PenStyle, color: RGBA, width: CGFloat, size: CGSize, id: UUID) -> Stroke {
        let n = 96
        let x0: CGFloat = 4, span = size.width - 8, mid = size.height / 2, amp: CGFloat = 9
        let pts = (0...n).map { i -> InkPoint in
            let t = CGFloat(i) / CGFloat(n)
            return InkPoint(x: x0 + span * t, y: mid - amp * sin(3 * .pi * t), pressure: 1)
        }
        return Stroke(id: id, kind: .pen, color: color, width: width, points: pts, style: style)
    }

    /// Ảnh RGBA (premultiplied) trong suốt, `scale` pixel trên point; nil nếu không tạo được bitmap.
    public static func image(for style: PenStyle, scale: CGFloat) -> CGImage? {
        render(stroke(for: style), size: size, scale: scale, chip: false)
    }

    /// Ảnh bút yêu thích: nét đúng màu / kiểu / độ dày (dày tối đa `presetMaxWidth`) trên một thẻ giấy bo góc
    /// gần trắng viền mảnh, nên bút đen vẫn thấy rõ trong menu tối. Không phải ảnh template.
    public static func presetImage(style: PenStyle, color: RGBA, width: CGFloat, scale: CGFloat) -> CGImage? {
        let s = stroke(style: style, color: color.withAlpha(1), width: min(max(width, 0.5), presetMaxWidth),
                       size: presetSize, id: UUID())
        return render(s, size: presetSize, scale: scale, chip: true)
    }

    private static func render(_ stroke: Stroke, size: CGSize, scale: CGFloat, chip: Bool) -> CGImage? {
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.scaleBy(x: scale, y: scale)
        if chip {
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
            let path = CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(CGColor(srgbRed: 0.98, green: 0.98, blue: 0.97, alpha: 1))
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.2))
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
        var o = RenderOptions()
        o.scale = scale
        PageRenderer.drawStrokes([stroke], kind: .pen, in: ctx, options: o)
        return ctx.makeImage()
    }
}
