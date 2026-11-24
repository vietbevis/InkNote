import AppKit
import InkNoteCore

/// Một trang trên canvas. Nhận sự kiện chuột/bút (kể cả lực nhấn từ bảng vẽ như XP-Pen Deco 640),
/// vẽ trang bằng PageRenderer. Hệ toạ độ của view = hệ toạ độ trang (point, gốc trên-trái);
/// phóng to/thu nhỏ do NSScrollView.magnification lo.
final class PageCanvasView: NSView, NSTextViewDelegate, PageCanvasHost {
    let pageID: UUID
    weak var editor: NotebookEditor?

    private enum DragState {
        case none
        case ink
        case erase
        case lasso
        case move(start: CGPoint)
        case resize(elementID: UUID, start: CGPoint, original: CGRect, text: TextContent?)
        case pan(lastWindowPoint: CGPoint)
    }

    private var dragState: DragState = .none
    private let pressureCurve = PressureCurve()

    // Nét đang vẽ
    private var liveKind: StrokeKind = .pen
    private var livePoints: [InkPoint] = []
    private var liveColor: RGBA = .ink
    private var liveWidth: CGFloat = 2

    // Lasso / di chuyển / đổi kích thước
    private var lassoPoints: [CGPoint] = []
    private var moveOffset: CGSize = .zero
    private var resizeOverride: (id: UUID, frame: CGRect)?

    // Tẩy
    private var lastErasePoint: CGPoint?
    private var hoverPoint: CGPoint?

    // Trạng thái phụ
    private var penIsEraser = false
    private var spaceHeld = false
    private var trackingArea: NSTrackingArea?

    // Cache bitmap nền PDF
    private var bgImage: CGImage?
    private var bgScale: CGFloat = 0
    private var bgKey: PageBackground?

    // Soạn chữ
    private(set) var textView: NSTextView?
    private var editingID: UUID?
    private var editingContent = TextContent(string: "", fontSize: 16, color: .ink)

    init(pageID: UUID, editor: NotebookEditor) {
        self.pageID = pageID
        self.editor = editor
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var page: Page? { editor?.page(pageID) }
    private var magnification: CGFloat { max(enclosingScrollView?.magnification ?? 1, 0.01) }

    private var activeTool: Tool {
        if spaceHeld { return .hand }
        if penIsEraser { return .eraser }
        return editor?.tool ?? .pen
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let editor, let page, let ctx = NSGraphicsContext.current?.cgContext else { return }

        var opts = RenderOptions()
        opts.clip = dirtyRect
        if case .pdf(let asset, let index) = page.background {
            ensureBackgroundCache(asset: asset, index: index, page: page)
            opts.pdfBitmap = bgImage
        }
        if let sel = editor.selection, sel.pageID == pageID, case .move = dragState {
            opts.movingIDs = sel.allIDs
            opts.moveOffset = moveOffset
        }
        if let r = resizeOverride { opts.overrideFrames[r.id] = r.frame }
        if let editingID { opts.hiddenIDs.insert(editingID) }

        // Chỉ vẽ các nét gần vùng cần vẽ (lưới không gian); nét đang được kéo di chuyển thì mở rộng vùng truy vấn.
        var query = dirtyRect
        if opts.movingIDs.isEmpty == false {
            query = query.union(dirtyRect.offsetBy(dx: -moveOffset.width, dy: -moveOffset.height))
        }
        opts.visibleStrokeIndices = editor.strokeIndices(on: pageID, in: query)
        opts.scale = max(1, magnification) * (window?.backingScaleFactor ?? 2)

        PageRenderer.drawPage(page, in: ctx, assets: editor.assets, options: opts)

        // Nét đang vẽ
        if case .ink = dragState, !livePoints.isEmpty {
            let g = StrokeGeometry.make(kind: liveKind, width: liveWidth, points: livePoints)
            if liveKind == .highlighter {
                PageRenderer.beginHighlighterLayer(ctx, clip: dirtyRect)
                PageRenderer.draw(g, kind: liveKind, color: liveColor, in: ctx)
                PageRenderer.endHighlighterLayer(ctx)
            } else {
                PageRenderer.draw(g, kind: liveKind, color: liveColor, in: ctx)
            }
        }

        // Đường lasso
        if case .lasso = dragState, lassoPoints.count > 1 {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.2 / magnification)
            ctx.setLineDash(phase: 0, lengths: [4 / magnification, 3 / magnification])
            ctx.addLines(between: lassoPoints)
            ctx.strokePath()
            ctx.restoreGState()
        }

        drawSelection(in: ctx, editor: editor)

        // Vòng tròn tẩy
        if activeTool == .eraser, let h = hoverPoint {
            let r = editor.eraserSize / 2
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.gray.cgColor)
            ctx.setLineWidth(1 / magnification)
            ctx.strokeEllipse(in: CGRect(x: h.x - r, y: h.y - r, width: r * 2, height: r * 2))
            ctx.restoreGState()
        }
    }

    private func drawSelection(in ctx: CGContext, editor: NotebookEditor) {
        guard let sel = editor.selection, sel.pageID == pageID, var b = editor.selectionBounds() else { return }
        if case .move = dragState { b = b.offsetBy(dx: moveOffset.width, dy: moveOffset.height) }
        if let r = resizeOverride { b = r.frame }
        b = b.insetBy(dx: -4, dy: -4)
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1 / magnification)
        ctx.setLineDash(phase: 0, lengths: [5 / magnification, 3 / magnification])
        ctx.stroke(b)
        ctx.setLineDash(phase: 0, lengths: [])
        if let h = resizeHandleRect(for: b, sel: sel) {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(h)
            ctx.stroke(h)
        }
        ctx.restoreGState()
    }

    private func resizeHandleRect(for b: CGRect, sel: InkSelection) -> CGRect? {
        guard sel.strokeIDs.isEmpty, sel.elementIDs.count == 1 else { return nil }
        let s = 10 / magnification
        return CGRect(x: b.maxX - s / 2, y: b.maxY - s / 2, width: s, height: s)
    }

    private func ensureBackgroundCache(asset: String, index: Int, page: Page) {
        let wanted = magnification * (window?.backingScaleFactor ?? 2)
        let maxPixels: CGFloat = 24_000_000
        let cap = sqrt(maxPixels / max(1, page.size.width * page.size.height))
        let target = min(wanted, cap)
        if bgKey == page.background, bgImage != nil, bgScale >= target * 0.9, bgScale <= target * 1.8 { return }
        guard let rendered = editor?.assets.withPDF(asset, { doc -> CGImage? in
            guard let pdfPage = doc.page(at: index + 1) else { return nil }
            return PDFUtil.bitmap(pdfPage, size: page.size, scale: target)
        }), let image = rendered else {
            bgImage = nil
            return
        }
        bgImage = image
        bgScale = target
        bgKey = page.background
    }

    func purgeCaches() {
        bgImage = nil
        bgScale = 0
        bgKey = nil
    }

    // MARK: - Mouse / pen

    private func pressure(of event: NSEvent) -> CGFloat {
        guard editor?.usePressure ?? true, event.subtype == .tabletPoint else { return 1 }
        return pressureCurve.widthFactor(forPressure: Double(event.pressure))
    }

    override func mouseDown(with event: NSEvent) {
        guard let editor else { return }
        let p = convert(event.locationInWindow, from: nil)
        if textView != nil {
            commitTextEditing()
            if activeTool == .text { return }   // bấm ra ngoài = kết thúc soạn chữ
        }
        window?.makeFirstResponder(self)
        editor.setCurrentPage(pageID)

        switch activeTool {
        case .pen, .highlighter:
            NSEvent.isMouseCoalescingEnabled = false   // lấy đủ mẫu từ bút → nét mượt hơn
            beginInk(at: p, event: event)
        case .eraser:
            editor.clearSelection()
            editor.beginGesture(on: pageID)
            dragState = .erase
            lastErasePoint = nil
            eraseStep(to: p)
        case .lasso:
            lassoDown(at: p, event: event)
        case .text:
            textDown(at: p)
        case .hand:
            dragState = .pan(lastWindowPoint: event.locationInWindow)
            NSCursor.closedHand.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch dragState {
        case .ink:
            continueInk(at: p, event: event)
        case .erase:
            eraseStep(to: p)
        case .lasso:
            lassoPoints.append(p)
            let n = lassoPoints.count
            if n >= 2 {
                let a = lassoPoints[n - 2], b = lassoPoints[n - 1]
                let pad = 4 / magnification
                setNeedsDisplay(CGRect(x: min(a.x, b.x) - pad, y: min(a.y, b.y) - pad,
                                       width: abs(a.x - b.x) + pad * 2, height: abs(a.y - b.y) + pad * 2))
            }
        case .move(let start):
            moveOffset = CGSize(width: p.x - start.x, height: p.y - start.y)
            needsDisplay = true
        case .resize(let id, let start, let original, let text):
            let w = max(24, original.width + (p.x - start.x))
            let h: CGFloat
            if let text {
                h = TextMetrics.height(text, width: w)
            } else {
                h = w * original.height / max(original.width, 1)
            }
            resizeOverride = (id, CGRect(origin: original.origin, size: CGSize(width: w, height: h)))
            needsDisplay = true
        case .pan(let last):
            pan(to: event.locationInWindow, from: last)
            dragState = .pan(lastWindowPoint: event.locationInWindow)
        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let state = dragState
        dragState = .none
        NSEvent.isMouseCoalescingEnabled = true
        guard let editor else { return }
        switch state {
        case .ink:
            finishInk(event: event)
        case .erase:
            editor.endGesture()
            lastErasePoint = nil
        case .lasso:
            finishLasso()
        case .move:
            let d = moveOffset
            moveOffset = .zero
            if abs(d.width) > 0.01 || abs(d.height) > 0.01 { editor.translateSelection(by: d) }
        case .resize(let id, _, _, _):
            if let r = resizeOverride { editor.setElementFrame(id, on: pageID, frame: r.frame) }
            resizeOverride = nil
        case .pan:
            window?.invalidateCursorRects(for: self)
        case .none:
            break
        }
        needsDisplay = true
    }

    // MARK: Ink

    private func beginInk(at p: CGPoint, event: NSEvent) {
        guard let editor else { return }
        editor.clearSelection()
        liveKind = activeTool == .highlighter ? .highlighter : .pen
        liveColor = liveKind == .pen ? editor.penColor : editor.highlighterColor
        liveWidth = liveKind == .pen ? editor.penWidth : editor.highlighterWidth
        livePoints = [InkPoint(x: p.x, y: p.y, pressure: pressure(of: event))]
        dragState = .ink
        invalidateLive(lastCount: 1)
    }

    private func continueInk(at p: CGPoint, event: NSEvent) {
        guard let last = livePoints.last else { return }
        if hypot(p.x - last.x, p.y - last.y) < 0.35 / magnification { return }
        // Làm mượt lực nhấn theo thời gian để độ dày không giật.
        let raw = pressure(of: event)
        let pr = last.pressure + (raw - last.pressure) * 0.35
        livePoints.append(InkPoint(x: p.x, y: p.y, pressure: pr))
        invalidateLive(lastCount: 4)
    }

    private func invalidateLive(lastCount: Int) {
        let pts = livePoints.suffix(lastCount)
        guard let f = pts.first else { return }
        var r = CGRect(x: f.x, y: f.y, width: 0, height: 0)
        for p in pts { r = r.union(CGRect(x: p.x, y: p.y, width: 0, height: 0)) }
        let pad = liveWidth * 2 + 4
        setNeedsDisplay(r.insetBy(dx: -pad, dy: -pad))
    }

    private func finishInk(event: NSEvent) {
        guard let editor, !livePoints.isEmpty else { livePoints = []; return }
        var pts = InkMath.smooth(livePoints, radius: 0.8 / magnification)
        if liveKind == .highlighter,
           event.modifierFlags.contains(.shift) || editor.straightHighlighter {
            if event.modifierFlags.contains(.shift), let f = pts.first, let l = pts.last, pts.count > 1 {
                pts = [f, l]
            } else if let straight = StrokeOps.straightenedIfNearlyStraight(pts) {
                pts = straight
            }
        }
        livePoints = []
        let stroke = Stroke(kind: liveKind, color: liveColor, width: liveWidth, points: pts)
        editor.addStroke(stroke, to: pageID)
    }

    // MARK: Eraser

    private func eraseStep(to p: CGPoint) {
        guard let editor else { return }
        let r = editor.eraserSize / 2
        var samples: [CGPoint] = []
        if let last = lastErasePoint {
            let d = hypot(p.x - last.x, p.y - last.y)
            let n = max(1, Int(ceil(d / max(1, r * 0.5))))
            for k in 1...n {
                let t = CGFloat(k) / CGFloat(n)
                samples.append(CGPoint(x: last.x + (p.x - last.x) * t, y: last.y + (p.y - last.y) * t))
            }
        } else {
            samples = [p]
        }
        let oldHover = hoverPoint
        lastErasePoint = p
        hoverPoint = p
        if let dirty = editor.erase(on: pageID, samples: samples, radius: r) {
            setNeedsDisplay(dirty.insetBy(dx: -2, dy: -2))
        }
        invalidateHover(old: oldHover, new: p)
    }

    private func invalidateHover(old: CGPoint?, new: CGPoint?) {
        guard let editor else { return }
        let r = editor.eraserSize / 2 + 3 / magnification
        for q in [old, new].compactMap({ $0 }) {
            setNeedsDisplay(CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2))
        }
    }

    // MARK: Lasso

    private func lassoDown(at p: CGPoint, event: NSEvent) {
        guard let editor, let page else { return }
        if let sel = editor.selection, sel.pageID == pageID,
           let b = editor.selectionBounds()?.insetBy(dx: -4, dy: -4) {
            if let h = resizeHandleRect(for: b, sel: sel),
               h.insetBy(dx: -4 / magnification, dy: -4 / magnification).contains(p),
               let eid = sel.elementIDs.first,
               let el = page.elements.first(where: { $0.id == eid }) {
                var text: TextContent? = nil
                if case .text(let tc) = el.content { text = tc }
                dragState = .resize(elementID: eid, start: p, original: el.frame, text: text)
                return
            }
            if b.contains(p) {
                if event.clickCount == 2, sel.strokeIDs.isEmpty, sel.elementIDs.count == 1,
                   let el = page.elements.first(where: { sel.elementIDs.contains($0.id) }),
                   case .text = el.content {
                    editor.clearSelection()
                    beginTextEditing(existing: el, at: p)
                    return
                }
                moveOffset = .zero
                dragState = .move(start: p)
                return
            }
        }
        if let el = page.elements.last(where: { $0.frame.contains(p) }) {
            editor.select(on: pageID, strokes: [], elements: [el.id])
            moveOffset = .zero
            dragState = .move(start: p)
            return
        }
        editor.clearSelection()
        lassoPoints = [p]
        dragState = .lasso
    }

    private func finishLasso() {
        defer {
            lassoPoints = []
            needsDisplay = true
        }
        guard let editor, let page, lassoPoints.count > 2 else { return }
        let path = CGMutablePath()
        path.addLines(between: lassoPoints)
        path.closeSubpath()
        let box = path.boundingBox
        var strokes = Set<UUID>()
        var elements = Set<UUID>()
        for idx in editor.strokeIndices(on: pageID, in: box) {
            let s = page.strokes[idx]
            guard s.bounds.intersects(box) else { continue }
            var inside = 0
            for pt in s.points where path.contains(pt.cg) { inside += 1 }
            if CGFloat(inside) >= CGFloat(s.points.count) * 0.5 { strokes.insert(s.id) }
        }
        for e in page.elements where path.contains(CGPoint(x: e.frame.midX, y: e.frame.midY)) {
            elements.insert(e.id)
        }
        editor.select(on: pageID, strokes: strokes, elements: elements)
    }

    // MARK: Pan

    private func pan(to cur: CGPoint, from last: CGPoint) {
        guard let sv = enclosingScrollView else { return }
        let clip = sv.contentView
        let mag = sv.magnification
        var o = clip.bounds.origin
        o.x -= (cur.x - last.x) / mag
        o.y += (cur.y - last.y) / mag
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: o, size: clip.bounds.size)).origin)
        sv.reflectScrolledClipView(clip)
    }

    // MARK: - Hover / cursor

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero,
                               options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseMoved(with event: NSEvent) {
        let old = hoverPoint
        guard activeTool == .eraser else {
            if old != nil {
                hoverPoint = nil
                invalidateHover(old: old, new: nil)
            }
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        hoverPoint = p
        invalidateHover(old: old, new: p)
    }

    override func mouseExited(with event: NSEvent) {
        let old = hoverPoint
        hoverPoint = nil
        invalidateHover(old: old, new: nil)
    }

    private static let dotCursor: NSCursor = {
        let img = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { r in
            NSColor.darkGray.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2)).fill()
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: 4, y: 4))
    }()

    private func currentCursor() -> NSCursor {
        switch activeTool {
        case .pen, .highlighter, .lasso: return .crosshair
        case .eraser: return Self.dotCursor
        case .text: return .iBeam
        case .hand: return .openHand
        }
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: currentCursor())
    }

    func setNeedsRedraw(_ rect: CGRect?) {
        if let rect { setNeedsDisplay(rect) } else { needsDisplay = true }
    }

    func toolChanged() {
        window?.invalidateCursorRects(for: self)
        if hoverPoint != nil {
            let old = hoverPoint
            hoverPoint = nil
            invalidateHover(old: old, new: nil)
        }
    }

    override func tabletProximity(with event: NSEvent) {
        penIsEraser = event.isEnteringProximity && event.pointingDeviceType == .eraser
        window?.invalidateCursorRects(for: self)
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        guard let editor else { return super.keyDown(with: event) }
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        if mods.isEmpty {
            switch event.keyCode {
            case 51, 117:   // delete, forward delete
                editor.deleteSelection()
                return
            case 53:        // esc
                editor.clearSelection()
                return
            case 49:        // space: giữ để cuộn
                if !spaceHeld {
                    spaceHeld = true
                    window?.invalidateCursorRects(for: self)
                }
                return
            default:
                break
            }
            if let ch = event.charactersIgnoringModifiers?.lowercased(),
               let t = Tool.allCases.first(where: { $0.key == ch }) {
                editor.tool = t
                return
            }
        }
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "d" {
            editor.duplicateSelection()
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            spaceHeld = false
            window?.invalidateCursorRects(for: self)
            return
        }
        super.keyUp(with: event)
    }

    override func resignFirstResponder() -> Bool {
        if spaceHeld {
            spaceHeld = false
            window?.invalidateCursorRects(for: self)
        }
        return super.resignFirstResponder()
    }

    /// ⌘V khi trang đang focus: dán ảnh / file / chữ.
    @objc func paste(_ sender: Any?) {
        editor?.pasteFromClipboard(onto: pageID)
    }

    // MARK: - Text

    private func textDown(at p: CGPoint) {
        guard let editor, let page else { return }
        editor.clearSelection()
        if let el = page.elements.last(where: { $0.frame.contains(p) }), case .text = el.content {
            beginTextEditing(existing: el, at: p)
        } else {
            beginTextEditing(existing: nil, at: p)
        }
    }

    func beginTextEditing(existing: PageElement?, at p: CGPoint) {
        guard let editor, let page else { return }
        let frame: CGRect
        if let el = existing, case .text(let tc) = el.content {
            editingContent = tc
            editingID = el.id
            frame = el.frame
        } else {
            editingContent = TextContent(string: "", fontSize: editor.textSize, color: editor.penColor)
            editingID = UUID()
            let w = max(120, min(360, page.size.width - p.x - 24))
            let h = TextMetrics.height(editingContent, width: w)
            frame = CGRect(x: max(8, min(p.x, page.size.width - w - 8)), y: max(4, p.y - h / 2), width: w, height: h)
        }

        let tv = NSTextView(frame: frame)
        tv.appearance = NSAppearance(named: .aqua)
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.font = TextMetrics.font(editingContent)
        tv.textColor = editingContent.color.nsColor
        tv.typingAttributes = TextMetrics.attributes(editingContent)
        tv.insertionPointColor = .black
        tv.drawsBackground = true
        tv.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.92)
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.minSize = NSSize(width: frame.width, height: frame.height)
        tv.maxSize = NSSize(width: frame.width, height: .greatestFiniteMagnitude)
        tv.string = editingContent.string
        tv.delegate = self
        tv.wantsLayer = true
        tv.layer?.borderWidth = 1
        tv.layer?.borderColor = NSColor.controlAccentColor.cgColor

        addSubview(tv)
        textView = tv
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        setNeedsDisplay(frame.insetBy(dx: -4, dy: -4))
    }

    func commitTextEditing() {
        guard let tv = textView, let id = editingID else { return }
        textView = nil
        editingID = nil
        var content = editingContent
        content.string = tv.string
        let width = tv.frame.width
        let frame = CGRect(x: tv.frame.minX, y: tv.frame.minY, width: width,
                           height: TextMetrics.height(content, width: width))
        let oldFrame = tv.frame
        tv.delegate = nil
        tv.removeFromSuperview()
        editor?.commitText(on: pageID, id: id, content: content, frame: frame)
        setNeedsDisplay(frame.union(oldFrame).insetBy(dx: -6, dy: -6))
        if let w = window, w.firstResponder == nil || w.firstResponder === w {
            w.makeFirstResponder(self)
        }
    }

    func textDidEndEditing(_ notification: Notification) {
        commitTextEditing()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            commitTextEditing()
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    // MARK: - Drag & drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let editor else { return false }
        let p = convert(sender.draggingLocation, from: nil)
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            editor.handleDrop(urls, on: pageID, at: p)
            return true
        }
        if let img = NSImage(pasteboard: pb) {
            return editor.addImage(img, to: pageID, at: p)
        }
        return false
    }
}
