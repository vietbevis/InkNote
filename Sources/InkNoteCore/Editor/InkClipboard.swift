import AppKit

extension Stroke: Equatable {
    public static func == (a: Stroke, b: Stroke) -> Bool {
        a.id == b.id && a.kind == b.kind && a.color == b.color && a.width == b.width && a.style == b.style && a.points == b.points
    }
}

/// Clipboard của vùng chọn lasso: JSON riêng của InkNote (nét, phần tử, byte ảnh) + PNG trong suốt để dán sang app khác.
public enum InkClipboard {
    public static let type = NSPasteboard.PasteboardType("app.inknote.selection")
    public static let currentVersion = 1
    /// Lề quanh nội dung trong PNG (pt).
    static let pngPadding: CGFloat = 8
    /// Mỗi lần dán lặp lại lệch thêm bấy nhiêu (pt).
    static let repeatOffset: CGFloat = 16

    public struct Payload: Codable, Equatable {
        public var version: Int
        public var sourceNotebook: UUID
        public var sourcePage: UUID
        public var bounds: CGRect
        public var strokes: [Stroke]
        public var elements: [PageElement]
        /// Tên asset → byte tệp, cho mọi phần tử `.image(asset:)`.
        public var images: [String: Data]

        public init(version: Int = InkClipboard.currentVersion, sourceNotebook: UUID, sourcePage: UUID, bounds: CGRect,
                    strokes: [Stroke], elements: [PageElement], images: [String: Data]) {
            self.version = version; self.sourceNotebook = sourceNotebook; self.sourcePage = sourcePage
            self.bounds = bounds; self.strokes = strokes; self.elements = elements; self.images = images
        }
    }

    /// Mã hoá trước, rồi mới xoá clipboard; trả `true` chỉ khi JSON đã vào pasteboard.
    @discardableResult
    public static func write(_ p: Payload, png: Data?, to pb: NSPasteboard) -> Bool {
        guard let json = try? JSONEncoder().encode(p) else { return false }
        pb.clearContents()
        let ok = pb.setData(json, forType: type)
        if let png { pb.setData(png, forType: .png) }
        return ok
    }

    public static func read(from pb: NSPasteboard) -> Payload? {
        guard let data = pb.data(forType: type),
              let p = try? JSONDecoder().decode(Payload.self, from: data),
              p.version == currentVersion else { return nil }
        return p
    }

    /// PNG nền trong suốt (không giấy, không hoạ tiết) của riêng các mục trong payload.
    public static func png(of p: Payload, assets: AssetStore?, scale: CGFloat = 2) -> Data? {
        guard !p.bounds.isNull, !p.bounds.isInfinite else { return nil }
        let pad = pngPadding
        let d = CGSize(width: pad - p.bounds.minX, height: pad - p.bounds.minY)
        var page = Page(size: CGSize(width: p.bounds.width + 2 * pad, height: p.bounds.height + 2 * pad),
                        background: .paper(.blank))
        page.strokes = p.strokes.map { $0.translated(by: d) }
        page.elements = p.elements.map { e in
            var e = e; e.frame = e.frame.offsetBy(dx: d.width, dy: d.height); return e
        }
        // Giới hạn cạnh dài 4096 px: vùng chọn bảng trắng rất lớn vẫn ra PNG (độ phân giải thấp hơn), không cấp bộ nhớ khổng lồ.
        let scale = PageRenderer.cappedExportScale(for: page.size, requested: scale,
                                                   maxSide: 4096, maxPixels: 4096 * 4096).scale
        let w = max(1, Int((page.size.width * scale).rounded())), h = max(1, Int((page.size.height * scale).rounded()))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        var o = RenderOptions()
        o.scale = scale
        o.drawBackground = false
        o.fullResolutionImages = false
        PageRenderer.drawPage(page, in: ctx, assets: assets, options: o)
        guard let img = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
    }

    /// Phép tịnh tiến áp lên nội dung dán (thuần tuý).
    public static func placement(bounds: CGRect, targetPageSize: CGSize?, viewportCenter: CGPoint?,
                                 samePage: Bool, repeatCount: Int) -> CGSize {
        let step = repeatOffset * CGFloat(repeatCount)
        guard let size = targetPageSize else {
            var d = CGSize.zero
            if let c = viewportCenter { d = CGSize(width: c.x - bounds.midX, height: c.y - bounds.midY) }
            return CGSize(width: d.width + step, height: d.height + step)
        }
        var d = samePage ? CGSize(width: step, height: step) : .zero
        func fit(_ lo: CGFloat, _ len: CGFloat, _ limit: CGFloat, _ shift: CGFloat) -> CGFloat {
            if len > limit { return -lo }
            let moved = lo + shift
            if moved < 0 { return -lo }
            if moved + len > limit { return limit - len - lo }
            return shift
        }
        d.width = fit(bounds.minX, bounds.width, size.width, d.width)
        d.height = fit(bounds.minY, bounds.height, size.height, d.height)
        return d
    }
}
