import AppKit

// MARK: - Stroke geometry

/// Hình học đã tính sẵn của một nét. Nét bút được chia thành các "bucket" theo độ dày
/// (theo lực nhấn) để vẽ bằng vài lệnh stroke thay vì hàng trăm lệnh.
final class StrokeGeometry {
    let buckets: [(width: CGFloat, path: CGPath)]
    init(buckets: [(width: CGFloat, path: CGPath)]) { self.buckets = buckets }

    static let cache: NSCache<NSUUID, StrokeGeometry> = {
        let c = NSCache<NSUUID, StrokeGeometry>()
        c.countLimit = 30_000
        return c
    }()

    /// `InkPoint.pressure` đã là hệ số độ dày (tính bằng PressureCurve lúc ghi nét).
    static func pressureFactor(_ p: CGFloat) -> CGFloat { min(max(p, 0.2), 2.0) }

    static func geometry(for s: Stroke) -> StrokeGeometry {
        let key = s.id as NSUUID
        if let g = cache.object(forKey: key) { return g }
        let g = make(kind: s.kind, width: s.width, points: s.points)
        cache.setObject(g, forKey: key)
        return g
    }

    static func make(kind: StrokeKind, width: CGFloat, points rawPoints: [InkPoint]) -> StrokeGeometry {
        let points = InkMath.interpolate(rawPoints)
        guard let first = points.first else { return StrokeGeometry(buckets: []) }
        switch kind {
        case .highlighter:
            let path = CGMutablePath()
            path.move(to: first.cg)
            if points.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y)) }
            for p in points.dropFirst() { path.addLine(to: p.cg) }
            return StrokeGeometry(buckets: [(width: width, path: path)])
        case .pen:
            if points.count == 1 {
                let path = CGMutablePath()
                path.move(to: first.cg)
                path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
                return StrokeGeometry(buckets: [(width: width * pressureFactor(first.pressure), path: path)])
            }
            var dict: [Int: CGMutablePath] = [:]
            for i in 1..<points.count {
                let a = points[i - 1], b = points[i]
                let w = width * (pressureFactor(a.pressure) + pressureFactor(b.pressure)) / 2
                let key = max(1, Int((w * 8).rounded()))
                let path: CGMutablePath
                if let existing = dict[key] {
                    path = existing
                } else {
                    path = CGMutablePath()
                    dict[key] = path
                }
                path.move(to: a.cg)
                path.addLine(to: b.cg)
            }
            let buckets: [(width: CGFloat, path: CGPath)] = dict.map { (width: CGFloat($0.key) / 8, path: $0.value as CGPath) }
            return StrokeGeometry(buckets: buckets)
        }
    }
}

// MARK: - Geometry helpers

enum StrokeOps {
    static func distanceSq(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        var t: CGFloat = 0
        if len2 > 0 { t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) }
        let cx = a.x + t * dx - p.x, cy = a.y + t * dy - p.y
        return cx * cx + cy * cy
    }

    /// Tẩy cả nét: nét có bị chạm không?
    static func hits(_ s: Stroke, samples: [CGPoint], radius r: CGFloat) -> Bool {
        let r2 = r * r
        let pts = s.points
        guard let f = pts.first else { return false }
        if pts.count == 1 { return samples.contains { distanceSq($0, f.cg, f.cg) <= r2 } }
        for i in 1..<pts.count {
            let a = pts[i - 1].cg, b = pts[i].cg
            for q in samples where distanceSq(q, a, b) <= r2 { return true }
        }
        return false
    }

    static func densified(_ pts: [InkPoint], maxStep: CGFloat) -> [InkPoint] {
        guard pts.count > 1 else { return pts }
        var out: [InkPoint] = [pts[0]]
        out.reserveCapacity(pts.count)
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i]
            let d = hypot(b.x - a.x, b.y - a.y)
            let n = Int(d / maxStep)
            if n > 0 {
                for k in 1...n {
                    let t = CGFloat(k) / CGFloat(n + 1)
                    out.append(InkPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t,
                                        pressure: a.pressure + (b.pressure - a.pressure) * t))
                }
            }
            out.append(b)
        }
        return out
    }

    /// Tẩy từng phần: trả về các mảnh còn lại, hoặc nil nếu nét không bị chạm.
    static func erase(_ s: Stroke, samples: [CGPoint], radius r: CGFloat) -> [Stroke]? {
        let pts = densified(s.points, maxStep: max(1.5, r / 3))
        let r2 = r * r
        var touched = false
        var pieces: [[InkPoint]] = []
        var cur: [InkPoint] = []
        for p in pts {
            let inside = samples.contains { q in
                let dx = q.x - p.x, dy = q.y - p.y
                return dx * dx + dy * dy <= r2
            }
            if inside {
                touched = true
                if cur.count > 1 { pieces.append(cur) }
                cur = []
            } else {
                cur.append(p)
            }
        }
        if cur.count > 1 { pieces.append(cur) }
        guard touched else { return nil }
        return pieces.map { Stroke(kind: s.kind, color: s.color, width: s.width, points: $0) }
    }

    /// Nét bút dạ quang gần như thẳng → nắn thành đoạn thẳng (dễ highlight dòng chữ).
    static func straightenedIfNearlyStraight(_ pts: [InkPoint]) -> [InkPoint]? {
        guard pts.count > 2, let f = pts.first, var l = pts.last else { return nil }
        let len = hypot(l.x - f.x, l.y - f.y)
        guard len > 24 else { return nil }
        let tol = max(4, len * 0.06)
        for p in pts where sqrt(distanceSq(p.cg, f.cg, l.cg)) > tol { return nil }
        if abs(l.y - f.y) < len * 0.06 { l.y = f.y }          // gần nằm ngang → ngang hẳn
        else if abs(l.x - f.x) < len * 0.06 { l.x = f.x }     // gần thẳng đứng → đứng hẳn
        return [f, l]
    }
}

// MARK: - Text

enum TextMetrics {
    static func font(_ tc: TextContent) -> NSFont {
        tc.bold ? .boldSystemFont(ofSize: tc.fontSize) : .systemFont(ofSize: tc.fontSize)
    }

    static func attributes(_ tc: TextContent) -> [NSAttributedString.Key: Any] {
        [.font: font(tc), .foregroundColor: tc.color.nsColor]
    }

    static func height(_ tc: TextContent, width: CGFloat) -> CGFloat {
        let s = tc.string.isEmpty ? " " : tc.string
        let r = NSAttributedString(string: s, attributes: attributes(tc))
            .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(r.height) + 4
    }
}

// MARK: - PDF

enum PDFUtil {
    static func displaySize(_ p: CGPDFPage) -> CGSize {
        let r = p.getBoxRect(.cropBox)
        let rot = ((Int(p.rotationAngle) % 360) + 360) % 360
        return (rot == 90 || rot == 270) ? CGSize(width: r.height, height: r.width) : r.size
    }

    /// Vẽ trang PDF (vector) vào context đang ở hệ toạ độ "lật" (gốc trên-trái).
    static func draw(_ p: CGPDFPage, size: CGSize, in ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.concatenate(p.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        ctx.clip(to: p.getBoxRect(.cropBox))
        ctx.drawPDFPage(p)
        ctx.restoreGState()
    }

    /// Render trang PDF thành bitmap (dùng làm cache nền khi hiển thị).
    static func bitmap(_ p: CGPDFPage, size: CGSize, scale: CGFloat) -> CGImage? {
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

// MARK: - Page renderer

struct RenderOptions {
    var clip: CGRect? = nil
    var pdfBitmap: CGImage? = nil
    var hiddenIDs: Set<UUID> = []
    var movingIDs: Set<UUID> = []
    var moveOffset: CGSize = .zero
    var overrideFrames: [UUID: CGRect] = [:]
}

/// Vẽ một trang vào CGContext có gốc toạ độ trên-trái (y hướng xuống), đơn vị = point của trang.
/// Dùng chung cho màn hình, thumbnail và xuất PDF/PNG.
enum PageRenderer {
    static func drawPage(_ page: Page, in ctx: CGContext, assets: AssetStore?, options o: RenderOptions = RenderOptions()) {
        ctx.saveGState()
        ctx.clip(to: CGRect(origin: .zero, size: page.size))
        drawBackground(page, in: ctx, assets: assets, options: o)

        // Thứ tự lớp: nền → ảnh → dạ quang → chữ → mực
        for el in page.elements where !o.hiddenIDs.contains(el.id) {
            if case .image = el.content { drawElement(el, frame: frame(of: el, o), in: ctx, assets: assets, clip: o.clip) }
        }
        drawStrokes(page.strokes, kind: .highlighter, in: ctx, options: o)
        for el in page.elements where !o.hiddenIDs.contains(el.id) {
            if case .text = el.content { drawElement(el, frame: frame(of: el, o), in: ctx, assets: assets, clip: o.clip) }
        }
        drawStrokes(page.strokes, kind: .pen, in: ctx, options: o)
        ctx.restoreGState()
    }

    static func frame(of el: PageElement, _ o: RenderOptions) -> CGRect {
        if let f = o.overrideFrames[el.id] { return f }
        if o.movingIDs.contains(el.id) { return el.frame.offsetBy(dx: o.moveOffset.width, dy: o.moveOffset.height) }
        return el.frame
    }

    /// Độ mờ chung của lớp dạ quang. Các nét dạ quang được vẽ đặc vào một transparency layer
    /// rồi mới phủ lên trang ở độ mờ này → chỗ chồng nhau vẫn đều màu (ý tưởng từ Scarlability).
    static let highlighterOpacity: CGFloat = 0.5

    static func drawStrokes(_ strokes: [Stroke], kind: StrokeKind, in ctx: CGContext, options o: RenderOptions) {
        if kind == .highlighter {
            let visible = strokes.filter { s in
                guard s.kind == .highlighter, !o.hiddenIDs.contains(s.id) else { return false }
                guard let clip = o.clip else { return true }
                let b = o.movingIDs.contains(s.id) ? s.bounds.offsetBy(dx: o.moveOffset.width, dy: o.moveOffset.height) : s.bounds
                return b.intersects(clip)
            }
            guard !visible.isEmpty else { return }
            beginHighlighterLayer(ctx, clip: o.clip ?? ctx.boundingBoxOfClipPath)
            drawStrokeList(visible, in: ctx, options: o)
            endHighlighterLayer(ctx)
            return
        }
        drawStrokeList(strokes.filter { $0.kind == kind }, in: ctx, options: o)
    }

    static func beginHighlighterLayer(_ ctx: CGContext, clip: CGRect) {
        ctx.saveGState()
        ctx.setAlpha(highlighterOpacity)
        ctx.setBlendMode(.multiply)
        ctx.beginTransparencyLayer(in: clip, auxiliaryInfo: nil)
    }

    static func endHighlighterLayer(_ ctx: CGContext) {
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private static func drawStrokeList(_ strokes: [Stroke], in ctx: CGContext, options o: RenderOptions) {
        for s in strokes where !o.hiddenIDs.contains(s.id) {
            let moving = o.movingIDs.contains(s.id)
            let b = moving ? s.bounds.offsetBy(dx: o.moveOffset.width, dy: o.moveOffset.height) : s.bounds
            if let clip = o.clip, !b.intersects(clip) { continue }
            if moving {
                ctx.saveGState()
                ctx.translateBy(x: o.moveOffset.width, y: o.moveOffset.height)
            }
            draw(StrokeGeometry.geometry(for: s), kind: s.kind, color: s.color, in: ctx)
            if moving { ctx.restoreGState() }
        }
    }

    static func draw(_ g: StrokeGeometry, kind: StrokeKind, color: RGBA, in ctx: CGContext) {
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
        for b in g.buckets {
            ctx.setLineWidth(b.width)
            ctx.addPath(b.path)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    static func withAppKit(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    static func drawImageFlipped(_ img: CGImage, in rect: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    static func drawBackground(_ page: Page, in ctx: CGContext, assets: AssetStore?, options o: RenderOptions) {
        let rect = CGRect(origin: .zero, size: page.size)
        switch page.background {
        case .paper(let style):
            drawPaper(style, size: page.size, color: page.paperColor, in: ctx)
        case .pdf(let asset, let index):
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(rect)
            if let img = o.pdfBitmap {
                drawImageFlipped(img, in: rect, ctx)
            } else if let p = assets?.pdf(asset)?.page(at: index + 1) {
                PDFUtil.draw(p, size: page.size, in: ctx)
            }
        case .image(let asset):
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(rect)
            if let img = assets?.image(asset) {
                withAppKit(ctx) {
                    img.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
        }
    }

    static func drawElement(_ el: PageElement, frame: CGRect, in ctx: CGContext, assets: AssetStore?, clip: CGRect?) {
        if let clip, !frame.insetBy(dx: -2, dy: -2).intersects(clip) { return }
        switch el.content {
        case .image(let asset):
            if let img = assets?.image(asset) {
                withAppKit(ctx) {
                    img.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            } else {
                ctx.setFillColor(CGColor(gray: 0.85, alpha: 1))
                ctx.fill(frame)
            }
        case .text(let tc):
            withAppKit(ctx) {
                let rect = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: max(frame.height, 10_000))
                NSAttributedString(string: tc.string, attributes: TextMetrics.attributes(tc))
                    .draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
            }
        }
    }

    static func drawPaper(_ style: PaperStyle, size: CGSize, color: RGBA, in ctx: CGContext) {
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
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
            let s: CGFloat = 18
            ctx.setStrokeColor(CGColor(srgbRed: 0.55, green: 0.70, blue: 0.88, alpha: 0.4))
            var x = s
            while x < size.width {
                ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: size.height)); x += s
            }
            var y = s
            while y < size.height {
                ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: size.width, y: y)); y += s
            }
            ctx.strokePath()
        case .dotted:
            let s: CGFloat = 18, r: CGFloat = 0.9
            ctx.setFillColor(CGColor(gray: 0.55, alpha: 0.7))
            var y = s
            while y < size.height {
                var x = s
                while x < size.width {
                    ctx.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    x += s
                }
                y += s
            }
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    // MARK: Raster / export

    static func renderImage(_ page: Page, assets: AssetStore?, scale: CGFloat) -> CGImage? {
        let w = max(1, Int((page.size.width * scale).rounded()))
        let h = max(1, Int((page.size.height * scale).rounded()))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        drawPage(page, in: ctx, assets: assets)
        return ctx.makeImage()
    }

    static func pngData(page: Page?, assets: AssetStore?, width: CGFloat) -> Data? {
        guard let page, page.size.width > 0,
              let img = renderImage(page, assets: assets, scale: width / page.size.width)
        else { return nil }
        return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
    }

    /// Xuất PDF: nền PDF giữ nguyên dạng vector, nét mực cũng là vector.
    static func exportPDF(pages: [Page], assets: AssetStore, to url: URL) throws {
        guard let first = pages.first else { return }
        var box = CGRect(origin: .zero, size: first.size)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw NSError(domain: "InkNote", code: 1, userInfo: [NSLocalizedDescriptionKey: "Không tạo được file PDF."])
        }
        for page in pages {
            var mb = CGRect(origin: .zero, size: page.size)
            let boxData = Data(bytes: &mb, count: MemoryLayout<CGRect>.size)
            let info = [kCGPDFContextMediaBox as String: boxData] as CFDictionary
            ctx.beginPDFPage(info)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: page.size.height)
            ctx.scaleBy(x: 1, y: -1)
            drawPage(page, in: ctx, assets: assets)
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }
}
