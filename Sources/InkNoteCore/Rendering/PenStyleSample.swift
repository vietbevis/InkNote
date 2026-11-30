import Foundation
import CoreGraphics

/// Nét minh hoạ cho từng kiểu bút (menu "Kiểu nét"): một đường lượn S dốc (độ dốc tới ~50°, để ngòi bút máy thấy rõ nét mảnh / đậm), vẽ bằng chính `PageRenderer`
/// nên giống hệt nét thật của kiểu đó. Đen đặc trên nền trong suốt (ảnh template, hệ thống tự nhuộm màu).
public enum PenStyleSample {
    /// Kích thước ảnh theo point.
    public static let size = CGSize(width: 76, height: 22)
    /// Độ dày đại diện: đủ lớn để thấy gạch (3w nét, 2w trống) và hạt bút chì.
    public static let width: CGFloat = 2.8

    /// Id riêng theo (kiểu, biến thể, độ dày): bộ nhớ đệm hình học của renderer khoá theo id nét và đã nướng độ dày
    /// vào hình học, nên độ dày khác nhau phải có id khác nhau. Độ dày được làm tròn 0,1 → số khoá có giới hạn.
    private static func id(for style: PenStyle, variant: UInt8, width: CGFloat) -> UUID {
        let i = UInt8(PenStyle.allCases.firstIndex(of: style) ?? 0)
        let q = UInt32(max(0, min((width * 10).rounded(), 1_000_000)))
        return UUID(uuid: (0x5A, 0x3F, 0x1E, 0x00, 0, 0, 0x40, 0, 0x80, 0, variant, i,
                           UInt8(q >> 24 & 0xFF), UInt8(q >> 16 & 0xFF), UInt8(q >> 8 & 0xFF), UInt8(q & 0xFF)))
    }

    private static func curve(id: UUID, style: PenStyle, color: RGBA, width: CGFloat, size: CGSize, amp: CGFloat,
                              inset: CGFloat = 4) -> Stroke {
        let n = 96
        let x0 = inset, span = size.width - 2 * inset, mid = size.height / 2
        let pts = (0...n).map { i -> InkPoint in
            let t = CGFloat(i) / CGFloat(n)
            return InkPoint(x: x0 + span * t, y: mid - amp * sin(3 * .pi * t), pressure: 1)
        }
        return Stroke(id: id, kind: .pen, color: color, width: width, points: pts, style: style)
    }

    public static func stroke(for style: PenStyle, color: RGBA = RGBA(0, 0, 0, 1), width: CGFloat = PenStyleSample.width) -> Stroke {
        curve(id: id(for: style, variant: 0, width: width), style: style, color: color, width: width, size: size, amp: 9)
    }

    /// Kích thước (point) ảnh xem trước của một ô độ dày: đủ cao cho độ dày tối đa của ô.
    public static func previewSize(for slot: WidthSlot) -> CGSize {
        CGSize(width: 200, height: ceil(slot.range.upperBound) + 16)
    }

    /// Nét lượn xem trước cho bảng chọn độ dày: canvas theo `previewSize`, biên độ nhỏ để nét dày nhất vẫn lọt; vẽ 1:1.
    public static func preview(for style: PenStyle, color: RGBA, width: CGFloat, slot: WidthSlot, scale: CGFloat) -> CGImage? {
        let sz = previewSize(for: slot)
        let s = curve(id: id(for: style, variant: slot == .highlighter ? 2 : 1, width: width), style: style, color: color,
                      width: width, size: sz, amp: 5,
                      // Đầu nét tròn lồi ra nửa độ dày: chừa lề theo độ dày tối đa của ô để nét dày nhất không chạm mép.
                      inset: slot.range.upperBound / 2 + 6)
        return render(s, size: sz, scale: scale)
    }

    /// Ảnh RGBA (premultiplied) trong suốt, `scale` pixel trên point; nil nếu không tạo được bitmap.
    public static func image(for style: PenStyle, scale: CGFloat) -> CGImage? {
        render(stroke(for: style), size: size, scale: scale)
    }

    /// Cùng nét lượn S, vẽ đúng màu và độ dày (không phải ảnh template).
    public static func image(for style: PenStyle, color: RGBA, width: CGFloat, scale: CGFloat) -> CGImage? {
        render(stroke(for: style, color: color, width: width), size: size, scale: scale)
    }

    private static func render(_ stroke: Stroke, size: CGSize, scale: CGFloat) -> CGImage? {
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.scaleBy(x: scale, y: scale)
        var o = RenderOptions()
        o.scale = scale
        PageRenderer.drawStrokes([stroke], kind: .pen, in: ctx, options: o)
        return ctx.makeImage()
    }
}
