import AppKit

public struct RenderOptions {
    public var clip: CGRect? = nil
    public var pdfBitmap: CGImage? = nil
    public var hiddenIDs: Set<UUID> = []
    public var movingIDs: Set<UUID> = []
    public var moveOffset: CGSize = .zero
    /// Phóng đang kéo của `movingIDs` (áp trước, rồi mới đến `moveOffset`; mỗi lúc chỉ một trong hai khác không).
    public var selectionScale: SelectionScale? = nil
    public var overrideFrames: [UUID: CGRect] = [:]
    /// Nếu có: chỉ vẽ các nét có chỉ số này (đã sắp tăng dần), ví dụ kết quả của `SpatialGrid.query`.
    public var visibleStrokeIndices: [Int]? = nil
    /// Hệ số phóng khi hiển thị (điểm → pixel) — dùng để chọn độ phân giải ảnh cần giải mã.
    public var scale: CGFloat = 2
    /// false cho bảng trắng: không cắt theo khung trang.
    public var clipToPage: Bool = true
    /// false cho view trên main thread: nền PDF chưa có bitmap thì chỉ tô trắng (không render PDF đồng bộ).
    public var allowSynchronousPDF: Bool = true
    /// false cho view trên main thread: nền ảnh chỉ lấy từ cache (chưa có → màu giấy), không giải mã đồng bộ.
    public var allowSynchronousImages: Bool = true
    /// true khi xuất: ảnh được giải mã ở độ phân giải gốc (không thu nhỏ theo kích thước hiển thị).
    public var fullResolutionImages: Bool = false
    /// true cho tile bảng trắng: ảnh phần tử được giải mã đúng cỡ cần (khung × `scale`, không làm tròn lên luỹ thừa 2)
    /// → vẽ vào tile gần 1:1. Thu nhỏ một ảnh lớn khi vẽ tốn 5–7 ms mỗi tile (CG lấy mẫu lại cả vùng lớn), vẽ 1:1
    /// chỉ ~1,5 ms. Mật độ tile là luỹ thừa 2 nên mỗi ảnh chỉ có vài cỡ rời rạc (mỗi cấp một cỡ).
    public var exactImageSize: Bool = false
    /// Gọi (tên tệp, maxPixel) khi `allowSynchronousImages == false` mà cache chưa có ảnh: người gọi giải mã nền rồi vẽ lại.
    public var onImageMiss: (@Sendable (String, CGFloat) -> Void)? = nil
    /// Vùng tô nền khi `clipToPage == false` (mặc định: khung trang).
    public var backgroundRect: CGRect? = nil
    /// false cho tile bảng trắng: nền (giấy/hoạ tiết) do view vẽ, tile trong suốt.
    public var drawBackground: Bool = true
    /// LOD: nếu có, bỏ qua các nét có cạnh dài nhất của bounds × `scale` nhỏ hơn giá trị này (pixel).
    public var minStrokeScreenSize: CGFloat? = nil
    /// LOD: nét có cạnh dài nhất × `scale` nhỏ hơn giá trị này (pixel) được vẽ thành polyline thô
    /// (không nội suy Catmull-Rom, không tạo cache hình học) — nhanh khi thu nhỏ bảng trắng rất xa.
    public var simplifyBelowScreenSize: CGFloat? = nil
    public init() {}

    /// Nét có đủ lớn trên màn hình để vẽ không (theo `minStrokeScreenSize`).
    /// Phóng (nếu có) rồi dời: phép biến đổi áp cho `movingIDs`.
    public var movingTransform: CGAffineTransform {
        let t = selectionScale?.transform ?? .identity
        return t.concatenating(CGAffineTransform(translationX: moveOffset.width, y: moveOffset.height))
    }

    @inline(__always)
    func isLargeEnough(_ b: CGRect) -> Bool {
        guard let m = minStrokeScreenSize else { return true }
        return max(b.width, b.height) * scale >= m
    }
}

/// Vẽ một trang vào CGContext có gốc toạ độ trên-trái (y hướng xuống), đơn vị = point của trang.
/// Dùng chung cho màn hình, thumbnail và xuất PDF/PNG. Có thể gọi ngoài main thread.
public enum PageRenderer {
    public static func drawPage(_ page: Page, in ctx: CGContext, assets: AssetStore?, options o: RenderOptions = RenderOptions()) {
        ctx.saveGState()
        if o.clipToPage { ctx.clip(to: CGRect(origin: .zero, size: page.size)) }
        if o.drawBackground { drawBackground(page, in: ctx, assets: assets, options: o) }

        let strokes: [Stroke]
        if let idx = o.visibleStrokeIndices {
            strokes = idx.compactMap { page.strokes.indices.contains($0) ? page.strokes[$0] : nil }
        } else {
            strokes = page.strokes
        }

        // Thứ tự lớp: nền → ảnh → dạ quang → chữ → mực
        for el in page.elements where !o.hiddenIDs.contains(el.id) {
            if case .image = el.content { drawElement(shown(el, o), frame: frame(of: el, o), in: ctx, assets: assets, clip: o.clip, scale: o.scale, fullResolution: o.fullResolutionImages,
                                                                  allowSynchronousImages: o.allowSynchronousImages, onImageMiss: o.onImageMiss,
                                                                  exactImageSize: o.exactImageSize) }
        }
        drawStrokes(strokes, kind: .highlighter, in: ctx, options: o)
        for el in page.elements where !o.hiddenIDs.contains(el.id) {
            if case .text = el.content { drawElement(shown(el, o), frame: frame(of: el, o), in: ctx, assets: assets, clip: o.clip, scale: o.scale) }
        }
        drawStrokes(strokes, kind: .pen, in: ctx, options: o)
        ctx.restoreGState()
    }

    public static func frame(of el: PageElement, _ o: RenderOptions) -> CGRect {
        if let f = o.overrideFrames[el.id] { return f }
        if o.selectionScale != nil, o.movingIDs.contains(el.id), case .text = el.content { return shown(el, o).frame }
        if o.movingIDs.contains(el.id) { return el.frame.applying(o.movingTransform) }
        return el.frame
    }

    /// Phần tử như sẽ được vẽ: chữ đang bị phóng đổi cả cỡ chữ để xem trước đúng.
    private static func shown(_ el: PageElement, _ o: RenderOptions) -> PageElement {
        if let s = o.selectionScale, o.movingIDs.contains(el.id), case .text = el.content {
            return el.scaled(by: s.factor, about: s.anchor)
        }
        return el
    }

    /// Độ mờ chung của lớp dạ quang. Các nét dạ quang được vẽ đặc vào một transparency layer
    /// rồi mới phủ lên trang ở độ mờ này → chỗ chồng nhau vẫn đều màu (ý tưởng từ Scarlability).
    public static let highlighterOpacity: CGFloat = 0.5

    public static func drawStrokes(_ strokes: [Stroke], kind: StrokeKind, in ctx: CGContext, options o: RenderOptions) {
        if kind == .highlighter {
            let visible = strokes.filter { s in
                guard s.kind == .highlighter, !o.hiddenIDs.contains(s.id) else { return false }
                guard let clip = o.clip else { return o.isLargeEnough(s.bounds) }
                let b = o.movingIDs.contains(s.id) ? s.bounds.applying(o.movingTransform) : s.bounds
                return b.intersects(clip) && o.isLargeEnough(b)
            }
            guard !visible.isEmpty else { return }
            beginHighlighterLayer(ctx, clip: o.clip ?? ctx.boundingBoxOfClipPath)
            drawStrokeList(visible, in: ctx, options: o)
            endHighlighterLayer(ctx)
            return
        }
        drawStrokeList(strokes.filter { $0.kind == kind }, in: ctx, options: o)
    }

    public static func beginHighlighterLayer(_ ctx: CGContext, clip: CGRect) {
        ctx.saveGState()
        ctx.setAlpha(highlighterOpacity)
        ctx.setBlendMode(.multiply)
        ctx.beginTransparencyLayer(in: clip, auxiliaryInfo: nil)
    }

    public static func endHighlighterLayer(_ ctx: CGContext) {
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private static func drawStrokeList(_ strokes: [Stroke], in ctx: CGContext, options o: RenderOptions) {
        for s in strokes where !o.hiddenIDs.contains(s.id) {
            let moving = o.movingIDs.contains(s.id)
            let b = moving ? s.bounds.applying(o.movingTransform) : s.bounds
            if let clip = o.clip, !b.intersects(clip) { continue }
            if !o.isLargeEnough(b) { continue }
            if moving {
                ctx.saveGState()
                ctx.concatenate(o.movingTransform)
            }
            if let lim = o.simplifyBelowScreenSize, max(b.width, b.height) * o.scale < lim {
                drawPolyline(s, in: ctx)
            } else {
                draw(StrokeGeometry.geometry(for: s), kind: s.kind, color: s.color, in: ctx)
            }
            if moving { ctx.restoreGState() }
        }
    }

    /// Vẽ nhanh: nối thẳng các điểm gốc với độ dày danh nghĩa (dùng khi nét chỉ vài pixel trên màn hình).
    /// Kiểu bút giữ dáng chung: nét đứt vẫn đứt, bút chì mờ theo độ đậm trung bình của hạt, bút máy mảnh hơn
    /// theo hệ số ngòi trung bình; không hạt, không bucket.
    static func drawPolyline(_ s: Stroke, in ctx: CGContext) {
        guard let first = s.points.first else { return }
        let style: PenStyle = s.kind == .highlighter ? .ballpoint : s.style
        ctx.saveGState()
        ctx.setLineCap(s.kind == .highlighter ? .square : .round)
        ctx.setLineJoin(.round)
        let alpha = style == .pencil ? StrokeGeometry.pencilAlpha * PencilGrain.meanKeep : 1
        ctx.setStrokeColor(s.color.withAlpha(alpha).cgColor)
        let w = style == .fountain ? s.width * fountainMeanFactor : s.width
        ctx.setLineWidth(w)
        let path = CGMutablePath()
        path.move(to: first.cg)
        if s.points.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y)) }
        for p in s.points.dropFirst() { path.addLine(to: p.cg) }
        ctx.addPath(style == .dashed ? dashed(path, StrokeGeometry.dashLengths(width: w), width: w) : path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Trung bình của `0.3 + 0.7|sin|` trên mọi hướng.
    static let fountainMeanFactor: CGFloat = 0.3 + 0.7 * 2 / .pi

    /// Đầu tròn kéo dài mỗi gạch thêm `w/2` hai đầu: rút ngắn gạch, nới khoảng trống để phần nhìn thấy đúng `dash`.
    static func dashPattern(_ dash: [CGFloat], width w: CGFloat) -> [CGFloat] {
        [max(dash[0] - w, w * 0.01), dash[1] + w]
    }

    /// Cắt path thành các gạch trước khi vẽ (thay vì `setLineDash`): bộ dash lúc raster của CG đôi khi bỏ mất
    /// khoảng trống trên polyline nhiều đoạn ngắn, còn `copy(dashingWithPhase:)` đo pha liên tục theo độ dài cung
    /// → nét đang vẽ (điểm thô) và nét đã chốt (điểm nội suy) có gạch ở cùng chỗ.
    static func dashed(_ path: CGPath, _ dash: [CGFloat], width w: CGFloat) -> CGPath {
        guard dash.count == 2 else { return path }
        return path.copy(dashingWithPhase: 0, lengths: dashPattern(dash, width: w))
    }

    public static func draw(_ g: StrokeGeometry, kind: StrokeKind, color: RGBA, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch kind {
        case .pen:
            ctx.setStrokeColor(color.withAlpha(1).cgColor)
        case .highlighter:
            // Vẽ đặc — độ mờ và blend được áp ở cấp transparency layer.
            ctx.setStrokeColor(color.withAlpha(1).cgColor)
            ctx.setLineCap(.square)
        }
        if g.alpha < 1 || g.grain {
            drawLayered(g, in: ctx)
        } else {
            strokeBuckets(g, in: ctx)
        }
        ctx.restoreGState()
    }

    private static func strokeBuckets(_ g: StrokeGeometry, in ctx: CGContext) {
        for b in g.buckets {
            ctx.setLineWidth(b.width)
            ctx.addPath(g.dash.map { dashed(b.path, $0, width: b.width) } ?? b.path)
            ctx.strokePath()
        }
    }

    /// Bút chì: cả nét vào một transparency layer (đoạn chồng nhau không đậm thêm), rồi phủ `alpha`.
    /// Hạt: trong layer, cắt theo mặt nạ `PencilGrain` neo theo toạ độ trang của vùng cần vẽ.
    private static func drawLayered(_ g: StrokeGeometry, in ctx: CGContext) {
        let clipBox = ctx.boundingBoxOfClipPath
        let area = g.bounds.isNull ? clipBox : g.bounds.intersection(clipBox)
        guard !area.isNull, !area.isEmpty else { return }
        let t = ctx.userSpaceToDeviceSpaceTransform
        let deviceScale = abs(t.a * t.d - t.b * t.c).squareRoot()
        let mask = g.grain && deviceScale >= PencilGrain.minDeviceScale ? PencilGrain.mask(covering: area) : nil
        // Không vẽ hạt (thu nhỏ quá) → vẫn giữ độ đậm trung bình như khi có hạt.
        ctx.setAlpha(g.grain && mask == nil ? g.alpha * PencilGrain.meanKeep : g.alpha)
        ctx.beginTransparencyLayer(in: area, auxiliaryInfo: nil)
        if let mask {
            ctx.saveGState()
            ctx.clip(to: mask.rect, mask: mask.image)
            strokeBuckets(g, in: ctx)
            ctx.restoreGState()
        } else {
            strokeBuckets(g, in: ctx)
        }
        ctx.endTransparencyLayer()
    }

    public static func drawImageFlipped(_ img: CGImage, in rect: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    public static func maxPixel(for size: CGSize, scale: CGFloat) -> CGFloat {
        ceil(max(size.width, size.height) * max(scale, 0.1))
    }

    public static func drawBackground(_ page: Page, in ctx: CGContext, assets: AssetStore?, options o: RenderOptions) {
        let rect = CGRect(origin: .zero, size: page.size)
        switch page.background {
        case .paper(let style):
            drawPaper(style, size: page.size, color: page.paperColor, in: ctx,
                      area: o.clipToPage ? nil : (o.backgroundRect ?? rect))
        case .pdf(let asset, let index):
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(rect)
            if let img = o.pdfBitmap {
                drawImageFlipped(img, in: rect, ctx)
            } else if o.allowSynchronousPDF {
                _ = assets?.withPDF(asset) { doc in
                    if let p = doc.page(at: index + 1) { PDFUtil.draw(p, size: page.size, in: ctx) }
                }
            }
        case .image(let asset):
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(rect)
            let mp = maxPixel(for: page.size, scale: o.scale)
            let img = o.allowSynchronousImages || o.fullResolutionImages
                ? assets?.image(asset, maxPixel: o.fullResolutionImages ? nil : mp)
                : assets?.cachedImage(asset, maxPixel: mp)?.image
            if let img {
                drawImageFlipped(img, in: rect, ctx)
            } else if !o.allowSynchronousImages {
                ctx.setFillColor(page.paperColor.cgColor)   // placeholder đến khi giải mã xong
                ctx.fill(rect)
                o.onImageMiss?(asset, mp)
            }
        }
    }

    public static func drawElement(_ el: PageElement, frame: CGRect, in ctx: CGContext, assets: AssetStore?,
                                   clip: CGRect?, scale: CGFloat = 2, fullResolution: Bool = false,
                                   allowSynchronousImages: Bool = true, onImageMiss: (@Sendable (String, CGFloat) -> Void)? = nil,
                                   exactImageSize: Bool = false) {
        if let clip {
            // Nền cũ của hộp chữ vẽ ra ngoài `frame` → cắt theo khung hiển thị (có lề), không theo frame.
            let visual = PageElement.visualBounds(el.content, frame: frame)
            if !visual.insetBy(dx: -2, dy: -2).intersects(clip) { return }
        }
        switch el.content {
        case .image(let asset):
            let mp = maxPixel(for: frame.size, scale: scale)
            let img = allowSynchronousImages || fullResolution
                ? assets?.image(asset, maxPixel: fullResolution ? nil : mp, exactSize: exactImageSize)
                : assets?.cachedImage(asset, maxPixel: mp)?.image
            if let img {
                drawImageFlipped(img, in: frame, ctx)
            } else {
                if !allowSynchronousImages { onImageMiss?(asset, mp) }
                ctx.setFillColor(CGColor(gray: 0.85, alpha: 1))
                ctx.fill(frame)
            }
        case .text(let tc):
            TextMetrics.draw(tc, in: frame, ctx)
        }
    }

    /// Vẽ giấy. `area` (nếu có) là vùng tô nền + hoạ tiết chấm/ô cho bảng trắng không giới hạn.
    public static func drawPaper(_ style: PaperStyle, size: CGSize, color: RGBA, in ctx: CGContext, area: CGRect? = nil) {
        let page = CGRect(origin: .zero, size: size)
        let fillArea = area ?? page
        ctx.setFillColor(color.cgColor)
        ctx.fill(fillArea)
        ctx.saveGState()
        ctx.setLineWidth(0.6)
        switch style {
        case .blank:
            break
        case .lined, .cornell:
            let top: CGFloat = 72, spacing: CGFloat = 24
            let bottom = style == .cornell ? size.height - 160 : size.height - 40
            ctx.setStrokeColor(CGColor(srgbRed: 0.55, green: 0.70, blue: 0.88, alpha: 0.6))
            var y = top
            while y <= bottom {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: size.width, y: y))
                y += spacing
            }
            ctx.strokePath()
            if style == .lined {
                ctx.setStrokeColor(CGColor(srgbRed: 0.90, green: 0.40, blue: 0.40, alpha: 0.5))
                ctx.move(to: CGPoint(x: 60, y: 0))
                ctx.addLine(to: CGPoint(x: 60, y: size.height))
                ctx.strokePath()
            } else {
                ctx.setStrokeColor(CGColor(srgbRed: 0.35, green: 0.50, blue: 0.70, alpha: 0.7))
                ctx.setLineWidth(1)
                let cue = (size.width * 0.28).rounded()
                ctx.move(to: CGPoint(x: cue, y: top - spacing))
                ctx.addLine(to: CGPoint(x: cue, y: bottom))
                ctx.move(to: CGPoint(x: 0, y: bottom + 12))
                ctx.addLine(to: CGPoint(x: size.width, y: bottom + 12))
                ctx.strokePath()
            }
        case .grid:
            let s = patternSpacing(18, in: ctx)
            ctx.setStrokeColor(CGColor(srgbRed: 0.55, green: 0.70, blue: 0.88, alpha: 0.4))
            var x = (floor(fillArea.minX / s) + 1) * s
            while x < fillArea.maxX {
                ctx.move(to: CGPoint(x: x, y: fillArea.minY)); ctx.addLine(to: CGPoint(x: x, y: fillArea.maxY)); x += s
            }
            var y = (floor(fillArea.minY / s) + 1) * s
            while y < fillArea.maxY {
                ctx.move(to: CGPoint(x: fillArea.minX, y: y)); ctx.addLine(to: CGPoint(x: fillArea.maxX, y: y)); y += s
            }
            ctx.strokePath()
        case .dotted:
            let s = patternSpacing(18, in: ctx), r: CGFloat = 0.9 * s / 18
            ctx.setFillColor(CGColor(gray: 0.55, alpha: 0.7))
            var y = (floor(fillArea.minY / s) + 1) * s
            while y < fillArea.maxY {
                var x = (floor(fillArea.minX / s) + 1) * s
                while x < fillArea.maxX {
                    ctx.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    x += s
                }
                y += s
            }
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    /// LOD cho hoạ tiết chấm/ô: nhân đôi khoảng cách tới khi ≥ 6 pixel thiết bị
    /// (vùng bảng trắng rất lớn ở tỉ lệ nhỏ không sinh hàng triệu chấm).
    static func patternSpacing(_ base: CGFloat, in ctx: CGContext) -> CGFloat {
        let m = ctx.ctm
        let px = max(hypot(m.a, m.b), hypot(m.c, m.d))
        guard px.isFinite, px > 0 else { return base }
        var s = base
        while s * px < 6 && s < 1e7 { s *= 2 }
        return s
    }

    // MARK: Content bounds (bảng trắng)

    /// Hợp của bounds mọi nét + khung mọi phần tử; nil nếu trang trống.
    public static func contentBounds(of page: Page) -> CGRect? {
        var r = CGRect.null
        for s in page.strokes where !s.bounds.isNull { r = r.union(s.bounds) }
        for e in page.elements { r = r.union(e.visualBounds) }
        return r.isNull ? nil : r
    }

    /// Khung bao phần thực sự hiện ra trên bảng: nét, ảnh, và chữ đo theo glyph (không tính phần trống của hộp chữ,
    /// hộp chữ rỗng bị bỏ qua). nil nếu không có gì để vẽ. Dùng cho xuất file và thumbnail.
    public static func drawnBounds(of page: Page) -> CGRect? {
        var r = CGRect.null
        for s in page.strokes where !s.bounds.isNull { r = r.union(s.bounds) }
        for e in page.elements {
            switch e.content {
            case .image: r = r.union(e.frame)
            case .text(let tc): if let b = TextMetrics.inkBounds(tc, in: e.frame) { r = r.union(b) }
            }
        }
        return r.isNull ? nil : r
    }

    // MARK: Raster / export

    /// Lề quanh nội dung khi xuất bảng trắng.
    public static let boardExportPadding: CGFloat = 32

    /// Vùng xuất của bảng trắng: khung nội dung thật + lề `boardExportPadding`, làm tròn ra điểm nguyên
    /// (bảng trống → khung danh nghĩa).
    public static func boardExportRegion(_ page: Page) -> CGRect {
        guard let b = drawnBounds(of: page) else { return CGRect(origin: .zero, size: Page.whiteboardNominalSize) }
        return b.insetBy(dx: -boardExportPadding, dy: -boardExportPadding).integral
    }

    /// Kết quả xuất PNG: dữ liệu, kích thước pixel thật và có bị hạ độ phân giải do vượt giới hạn không.
    public struct PNGExport: Sendable {
        public let data: Data
        public let pixelSize: CGSize
        public let scaledDown: Bool
    }

    public static let maxExportSide: CGFloat = 16_384
    public static let maxExportPixels: CGFloat = 200_000_000

    /// Tỉ lệ xuất thực tế: `requested`, hạ xuống nếu cạnh dài > `maxSide` hoặc tổng pixel > `maxPixels`.
    public static func cappedExportScale(for size: CGSize, requested: CGFloat,
                                         maxSide: CGFloat = maxExportSide,
                                         maxPixels: CGFloat = maxExportPixels) -> (scale: CGFloat, scaledDown: Bool) {
        let w = max(size.width, 1), h = max(size.height, 1)
        let bySide = maxSide / max(w, h)
        let byArea = (maxPixels / (w * h)).squareRoot()
        let s = min(requested, bySide, byArea)
        return (s, s < requested)
    }

    /// PNG của một trang (bảng trắng: vùng nội dung). Chạy được ngoài main: chỉ dùng snapshot `page` + `assets`.
    public static func pngExport(page: Page, isBoard: Bool, assets: AssetStore?, scale: CGFloat) -> PNGExport? {
        let region: CGRect? = isBoard ? boardExportRegion(page) : nil
        let size = region?.size ?? page.size
        let capped = cappedExportScale(for: size, requested: scale)
        guard let img = renderImage(page, assets: assets, scale: capped.scale, region: region, clipToPage: !isBoard,
                                    fullResolutionImages: true),
              let data = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
        else { return nil }
        return PNGExport(data: data, pixelSize: CGSize(width: img.width, height: img.height), scaledDown: capped.scaledDown)
    }

    /// PNG của vùng nội dung bảng trắng (giới hạn cạnh dài và tổng pixel — xem `cappedExportScale`).
    public static func boardPNGData(_ page: Page, assets: AssetStore?, scale: CGFloat) -> Data? {
        pngExport(page: page, isBoard: true, assets: assets, scale: scale)?.data
    }

    /// PDF một trang (vector) bao vùng nội dung bảng trắng.
    public static func exportBoardPDF(_ page: Page, assets: AssetStore, to url: URL) throws {
        let region = boardExportRegion(page)
        var box = CGRect(origin: .zero, size: region.size)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw NSError(domain: "InkNote", code: 1, userInfo: [NSLocalizedDescriptionKey: "Không tạo được file PDF."])
        }
        var o = RenderOptions()
        o.scale = 3
        o.fullResolutionImages = true
        o.clipToPage = false
        o.backgroundRect = region
        ctx.beginPDFPage(nil)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: region.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -region.minX, y: -region.minY)
        ctx.clip(to: region)
        drawPage(page, in: ctx, assets: assets, options: o)
        ctx.restoreGState()
        ctx.endPDFPage()
        ctx.closePDF()
    }

    /// Render một trang (hoặc một vùng `region` của trang) thành bitmap. `region` mặc định = cả trang.
    public static func renderImage(_ page: Page, assets: AssetStore?, scale: CGFloat,
                                   region: CGRect? = nil, clipToPage: Bool = true,
                                   fullResolutionImages: Bool = false, allowSynchronousPDF: Bool = true,
                                   pdfBitmap: CGImage? = nil, minStrokeScreenSize: CGFloat? = nil,
                                   simplifyBelowScreenSize: CGFloat? = nil) -> CGImage? {
        let area = region ?? CGRect(origin: .zero, size: page.size)
        let w = max(1, Int((area.width * scale).rounded()))
        let h = max(1, Int((area.height * scale).rounded()))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        var o = RenderOptions()
        o.scale = scale
        o.clipToPage = clipToPage
        o.fullResolutionImages = fullResolutionImages
        o.allowSynchronousPDF = allowSynchronousPDF
        o.pdfBitmap = pdfBitmap
        o.backgroundRect = area
        o.minStrokeScreenSize = minStrokeScreenSize
        o.simplifyBelowScreenSize = simplifyBelowScreenSize
        if region != nil { o.clip = area }
        drawPage(page, in: ctx, assets: assets, options: o)
        return ctx.makeImage()
    }

    public static func pngData(page: Page?, assets: AssetStore?, width: CGFloat) -> Data? {
        guard let page, page.size.width > 0,
              let img = renderImage(page, assets: assets, scale: width / page.size.width)
        else { return nil }
        return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
    }

    /// Thumbnail đại diện cho cả sổ: trang đầu (sổ tay) hoặc vùng nội dung (bảng trắng), rộng `width` pixel.
    public static func thumbnailPNG(for nb: Notebook, assets: AssetStore?, width: CGFloat) -> Data? {
        guard let page = nb.pages.first else { return nil }
        guard nb.isWhiteboard else { return pngData(page: page, assets: assets, width: width) }
        var region = boardExportRegion(page)
        region.size.width = max(region.width, 200)
        region.size.height = max(region.height, 120)
        // Chặn cả chiều cao: nội dung rất dài/hẹp không được tạo bitmap khổng lồ.
        let scale = min(width / region.width, width / region.height)
        // LOD: bảng rất lớn → bỏ nét nhỏ hơn nửa pixel trên thumbnail (lưu nền không vẽ hàng chục nghìn nét vô ích).
        guard let img = renderImage(page, assets: assets, scale: scale,
                                    region: region, clipToPage: false, minStrokeScreenSize: 0.5,
                                    simplifyBelowScreenSize: 8)
        else { return nil }
        return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
    }

    /// Xuất PDF: nền PDF giữ nguyên dạng vector, nét mực cũng là vector. Có thể gọi ngoài main thread
    /// từ bản snapshot (`[Page]` + `AssetStore`).
    public static func exportPDF(pages: [Page], assets: AssetStore, to url: URL) throws {
        guard let first = pages.first else { return }
        var box = CGRect(origin: .zero, size: first.size)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw NSError(domain: "InkNote", code: 1, userInfo: [NSLocalizedDescriptionKey: "Không tạo được file PDF."])
        }
        var o = RenderOptions()
        o.scale = 3
        o.fullResolutionImages = true
        for page in pages {
            var mb = CGRect(origin: .zero, size: page.size)
            let boxData = Data(bytes: &mb, count: MemoryLayout<CGRect>.size)
            let info = [kCGPDFContextMediaBox as String: boxData] as CFDictionary
            ctx.beginPDFPage(info)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: page.size.height)
            ctx.scaleBy(x: 1, y: -1)
            drawPage(page, in: ctx, assets: assets, options: o)
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }
}
