import AppKit
import InkNoteCore

/// Một trang trên canvas. Nhận sự kiện chuột/bút (kể cả lực nhấn từ bảng vẽ như XP-Pen Deco 640),
/// vẽ trang bằng PageRenderer. Hệ toạ độ của view = hệ toạ độ trang (point, gốc trên-trái);
/// phóng to/thu nhỏ do NSScrollView.magnification lo.
final class PageCanvasView: NSView, NSTextViewDelegate, PageCanvasHost {
    private(set) var pageID: UUID
    weak var editor: NotebookEditor?

    /// Máy trạng thái công cụ dùng chung với bảng trắng (toạ độ trang).
    private(set) var interaction: CanvasInteraction
    /// Kéo để cuộn (công cụ Cuộn / giữ Space) — chỉ view xử lý.
    private var panLast: CGPoint?
    private let pressureCurve = PressureCurve()

    // Trạng thái phụ
    private var penIsEraser = false
    private var spaceHeld = false
    private var trackingArea: NSTrackingArea?

    // Nền PDF: bitmap lấy từ PDFRenderService (placeholder → rõ nét), không bao giờ render đồng bộ.
    /// Mỗi loại yêu cầu (xem trước / bucket đầy đủ) chỉ có một token đang chờ trên mỗi view.
    private var previewToken: RenderToken?
    private var fullToken: RenderToken?
    /// Bitmap nền kém nhất đã vẽ lên view kể từ lần vô hiệu toàn bộ gần nhất (nil = có lần vẽ đang chờ / chưa vẽ;
    /// 0 = đã vẽ trang trắng). Bitmap mới chỉ gây vẽ lại khi nó thật sự khác thứ đang hiện.
    private var drawnBackgroundScale: CGFloat?
    /// Đang cuộn (do canvas báo): bucket bị giới hạn điểm ảnh; dừng cuộn thì nâng lên bucket thật.
    var isScrolling = false
    /// Tăng mỗi lần reset: completion của yêu cầu cũ (đã huỷ) bị bỏ qua.
    private var renderEpoch = 0
    private var failureCount = 0
    private var retryAfter = Date.distantPast
    private lazy var zoomDebounce = Debouncer(delay: 0.25) { [weak self] in self?.redrawBackground() }
    // Nền ảnh: giải mã nền, hiện màu giấy trong lúc chờ.
    private var bgImageDecoding = false

    // Soạn chữ
    private(set) var textView: NSTextView?
    private var editingID: UUID?
    private var editingContent = TextContent(string: "", fontSize: 16, color: .ink)
    private var editingFrame = CGRect.zero

    init(pageID: UUID, editor: NotebookEditor) {
        self.pageID = pageID
        self.editor = editor
        self.interaction = CanvasInteraction(editor: editor, pageID: pageID)
        super.init(frame: .zero)
        clipsToBounds = true   // macOS 14 không cắt mặc định; trang không được vẽ lấn sang trang/chrome bên cạnh
        interaction.onBeginTextEditing = { [weak self] el, p in self?.beginTextEditing(existing: el, at: p) }
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var page: Page? { editor?.page(pageID) }
    /// Góc phóng đang rê chuột lên (đổi con trỏ).
    private var hoverCorner: CanvasInteraction.Corner?
    private var magnification: CGFloat { max(enclosingScrollView?.magnification ?? 1, 0.01) }

    private var activeTool: Tool {
        if spaceHeld { return .hand }
        if penIsEraser { return .eraser }
        return editor?.tool ?? .pen
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let editor, let page, let ctx = NSGraphicsContext.current?.cgContext else { return }
        #if DEBUG || INKNOTE_PROBE
        let probeStart = RenderProbe.now()
        var probeBackground: CGFloat?
        defer { ScrollBench.pageDrew(pageID, ms: RenderProbe.now() - probeStart, background: probeBackground,
                                    dirtyFraction: Double(dirtyRect.width * dirtyRect.height / max(bounds.width * bounds.height, 1))) }
        #endif

        var opts = RenderOptions()
        opts.clip = dirtyRect
        opts.allowSynchronousPDF = false
        opts.allowSynchronousImages = false
        opts.onImageMiss = { [weak self] name, mp in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let assets = self?.editor?.assets else { return }
                    assets.requestDecode(name, maxPixel: mp) { [weak self] in self?.needsDisplay = true }
                }
            }
        }
        opts.scale = magnification * (window?.backingScaleFactor ?? 2)
        switch page.background {
        case .pdf(let asset, let index):
            let key = PDFPageKey(folder: editor.assets.folder, asset: asset, index: index)
            opts.pdfBitmap = backgroundImage(for: key, page: page, assets: editor.assets)
            #if DEBUG || INKNOTE_PROBE
            probeBackground = opts.pdfBitmap.map { CGFloat($0.width) / max(page.size.width, 1) }
            #endif
        case .image(let asset):
            ensureImageBackground(asset, page: page, assets: editor.assets, scale: opts.scale)
        case .paper:
            break
        }
        let moveOffset = interaction.moveOffset
        if let sel = editor.selection, sel.pageID == pageID {
            switch interaction.phase {
            case .move:
                opts.movingIDs = sel.allIDs
                opts.moveOffset = moveOffset
            case .scale:
                opts.movingIDs = sel.allIDs
                opts.selectionScale = interaction.selectionScale
            default: break
            }
        }
        if let r = interaction.resizeOverride { opts.overrideFrames[r.id] = r.frame }
        if let editingID { opts.hiddenIDs.insert(editingID) }

        // Chỉ vẽ các nét gần vùng cần vẽ (lưới không gian); nét đang được kéo di chuyển thì mở rộng vùng truy vấn.
        var query = dirtyRect
        if opts.movingIDs.isEmpty == false {
            query = query.union(dirtyRect.offsetBy(dx: -moveOffset.width, dy: -moveOffset.height))
            if opts.selectionScale != nil {
                // Phóng: nét đã phóng chạm vùng vẽ ⇔ nét gốc chạm ảnh ngược của vùng vẽ (nới lề cho bề dày nét).
                query = query.union(dirtyRect.applying(opts.movingTransform.inverted()).insetBy(dx: -24, dy: -24))
            }
        }
        opts.visibleStrokeIndices = editor.strokeIndices(on: pageID, in: query)

        PageRenderer.drawPage(page, in: ctx, assets: editor.assets, options: opts)

        // Nét đang vẽ
        if let live = interaction.live, !live.points.isEmpty {
            let g = live.geometry
            if live.kind == .highlighter {
                PageRenderer.beginHighlighterLayer(ctx, clip: dirtyRect)
                PageRenderer.draw(g, kind: live.kind, color: interaction.liveColor, in: ctx)
                PageRenderer.endHighlighterLayer(ctx)
            } else {
                PageRenderer.draw(g, kind: live.kind, color: interaction.liveColor, in: ctx)
            }
        }

        // Đường lasso
        let lassoPoints = interaction.lassoPath
        if lassoPoints.count > 1 {
            ctx.saveGState()
            ctx.setStrokeColor(Theme.NS.accent.cgColor)
            ctx.setLineWidth(1.2 / magnification)
            ctx.setLineDash(phase: 0, lengths: [4 / magnification, 3 / magnification])
            ctx.addLines(between: lassoPoints)
            ctx.strokePath()
            ctx.restoreGState()
        }

        drawSelection(in: ctx)

        // Vòng tròn tẩy
        if activeTool == .eraser, let h = interaction.hoverPoint {
            let r = editor.eraserSize / 2
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.gray.cgColor)
            ctx.setLineWidth(1 / magnification)
            ctx.strokeEllipse(in: CGRect(x: h.x - r, y: h.y - r, width: r * 2, height: r * 2))
            ctx.restoreGState()
        }
    }

    private func drawSelection(in ctx: CGContext) {
        guard let b = interaction.selectionDisplayBounds() else { return }
        ctx.saveGState()
        ctx.setStrokeColor(Theme.NS.accent.cgColor)
        ctx.setLineWidth(1 / magnification)
        ctx.setLineDash(phase: 0, lengths: [5 / magnification, 3 / magnification])
        ctx.stroke(b)
        ctx.setLineDash(phase: 0, lengths: [])
        if let h = interaction.resizeHandleRect(for: b) {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(h)
            ctx.stroke(h)
        }
        if let rects = interaction.scaleHandleRects(for: b) {
            for c in CanvasInteraction.Corner.allCases {
                guard let h = rects[c] else { continue }
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fill(h)
                ctx.stroke(h)
            }
        }
        ctx.restoreGState()
        ScaleLabel.draw(interaction: interaction, displayBounds: b, in: ctx, zoom: magnification, visible: visibleRect)
    }

    /// Giải mã nền ảnh ở luồng nền khi cache chưa có bucket đúng; vẽ lại khi xong.
    private func ensureImageBackground(_ asset: String, page: Page, assets: AssetStore, scale: CGFloat) {
        let mp = PageRenderer.maxPixel(for: page.size, scale: scale)
        guard assets.cachedImage(asset, maxPixel: mp)?.exact != true, !bgImageDecoding else { return }
        bgImageDecoding = true
        let epoch = renderEpoch
        assets.decodeImageAsync(asset, maxPixel: mp) { [weak self] in
            guard let self, self.renderEpoch == epoch else { return }
            self.bgImageDecoding = false
            self.needsDisplay = true
        }
    }

    /// Mật độ cần (độ phóng × backing scale) và bucket nên hiện lúc này (giới hạn điểm ảnh khi đang cuộn).
    private func backgroundDensities(_ page: Page) -> (needed: CGFloat, target: CGFloat) {
        let needed = magnification * (window?.backingScaleFactor ?? 2)
        return (needed, PDFRenderService.targetBucket(needed: needed, pageSize: page.size, scrolling: isScrolling))
    }

    /// Trả về bitmap tốt nhất đang có (kéo giãn nếu chưa đủ nét) và yêu cầu bản nét hơn khi cần.
    /// Chỉ tra cache + đặt yêu cầu; việc render chạy trên luồng nền của PDFRenderService.
    private func backgroundImage(for key: PDFPageKey, page: Page, assets: AssetStore) -> CGImage? {
        let (needed, target) = backgroundDensities(page)
        let best = PDFRenderService.shared.bestAvailable(key, density: target)
        drawnBackgroundScale = min(drawnBackgroundScale ?? .greatestFiniteMagnitude, best?.scale ?? 0)
        requestBackground(key, page: page, assets: assets, displayed: best?.scale, needed: needed, target: target)
        return best?.image
    }

    /// Xin bitmap nét hơn nếu cần — không vẽ gì; khi bitmap tới, `refreshBackground` quyết định có vẽ lại không.
    private func requestBackground(_ key: PDFPageKey, page: Page, assets: AssetStore,
                                   displayed: CGFloat?, needed: CGFloat, target: CGFloat) {
        guard PDFRenderService.needsRender(displayed: displayed, needed: needed, target: target) else { return }
        if Date() < retryAfter { return }   // đang lùi sau lỗi: không lặp nóng
        // Đang phóng to/thu nhỏ: chỉ giãn bitmap sẵn có; Debouncer vẽ lại khi yên 250 ms.
        if displayed != nil && !zoomDebounce.isIdle { return }
        guard fullToken == nil else { return }
        #if DEBUG
        if isHiddenOrHasHiddenAncestor { ViewBuildProbe.hiddenPDFRenders += 1 }
        #endif
        let service = PDFRenderService.shared
        let epoch = renderEpoch
        // Chưa có gì và trang chưa được đọc trước: xin bản xem trước nhỏ để khỏi trắng trong lúc chờ.
        // Có prefetch đang chạy cho đúng bucket thì chỉ việc nâng nó lên `.visible` (yêu cầu dưới) và chờ.
        if displayed == nil, previewToken == nil, !service.isRendering(key, bucket: target) {
            previewToken = service.request(key, pageSize: page.size, assets: assets, density: PDFRenderService.previewBucket,
                                           priority: .visible) { [weak self] img, _ in
                guard let self, self.renderEpoch == epoch else { return }
                self.previewToken = nil
                guard img != nil else { self.renderFinished(success: false); return }
                // Chờ một nhịp: nếu bản nét tới ngay sau thì chỉ vẽ một lần (bỏ bước xem trước).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) { [weak self] in
                    guard let self, self.renderEpoch == epoch, let d = self.drawnBackgroundScale,
                          d < PDFRenderService.previewBucket else { return }
                    self.redrawBackground()
                }
            }
        }
        fullToken = service.request(key, pageSize: page.size, assets: assets, density: target,
                                    maxPixels: PDFRenderService.pixelCap(scrolling: isScrolling), priority: .visible) { [weak self] img, _ in
            guard let self, self.renderEpoch == epoch else { return }
            self.fullToken = nil
            self.renderFinished(success: img != nil)
        }
    }

    /// Bitmap trong cache có thể đã tốt hơn thứ đang hiện (prefetch xong, render xong, dừng cuộn):
    /// vẽ lại khi bitmap tốt nhất khác bitmap đã vẽ và (nét hơn hoặc đã đạt yêu cầu); ngược lại xin bản cần.
    func refreshBackground() {
        guard let editor, let page, case .pdf(let asset, let index) = page.background else { return }
        guard let drawn = drawnBackgroundScale else { return }   // đang có lần vẽ chờ: nó sẽ tự lấy bản tốt nhất
        let key = PDFPageKey(folder: editor.assets.folder, asset: asset, index: index)
        let (needed, target) = backgroundDensities(page)
        let best = PDFRenderService.shared.bestAvailable(key, density: target)
        if let b = best?.scale, abs(b - drawn) > 1e-3,
           b > drawn || !PDFRenderService.needsRender(displayed: b, needed: needed, target: target) {
            redrawBackground()
            return
        }
        requestBackground(key, page: page, assets: editor.assets, displayed: best?.scale, needed: needed, target: target)
    }

    /// Canvas báo hết cuộn: bucket đích trở lại không giới hạn.
    func scrollingEnded() {
        isScrolling = false
        refreshBackground()
    }

    private func redrawBackground() {
        drawnBackgroundScale = nil
        needsDisplay = true
    }

    /// Thành công → xoá backoff, vẽ lại nếu đáng. Thất bại → lùi (2 s, 4 s … tối đa 30 s) rồi vẽ lại để thử lại.
    private func renderFinished(success: Bool) {
        if success { failureCount = 0; retryAfter = .distantPast; refreshBackground(); return }
        failureCount += 1
        let delay = min(2.0 * pow(2, Double(failureCount - 1)), 30)
        retryAfter = Date().addingTimeInterval(delay)
        let epoch = renderEpoch
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.02) { [weak self] in
            guard let self, self.renderEpoch == epoch else { return }
            self.redrawBackground()
        }
    }

    /// Huỷ đúng các yêu cầu của view này (không huỷ theo trang). Gọi khi thu hồi.
    private func cancelRenders() {
        renderEpoch += 1
        if let t = previewToken { PDFRenderService.shared.cancel(t) }
        if let t = fullToken { PDFRenderService.shared.cancel(t) }
        previewToken = nil
        fullToken = nil
    }

    /// Gọi khi độ phóng thay đổi (đặt mốc để debounce việc xin bitmap mới).
    func noteMagnificationChange() {
        // Viền đứt / tay nắm của ô đang soạn giữ đúng cỡ trên màn hình.
        if let tv = textView { RichTextEditing.layout(tv, textFrame: editingFrame, scale: 1, pointSize: 1 / magnification) }
        zoomDebounce.trigger()
        redrawBackground()
    }

    /// Đang soạn chữ hoặc đang kéo (vẽ, tẩy, di chuyển…): không được thu hồi view này.
    var isBusy: Bool {
        textView != nil || interaction.isBusy || panLast != nil
    }

    /// Tái sử dụng view cho trang khác: xoá mọi trạng thái tạm. Gọi khi view không busy.
    func prepareForReuse(pageID newID: UUID) {
        cancelRenders()   // chỉ token của view này; lần gọi thứ hai là no-op
        #if DEBUG || INKNOTE_PROBE
        ScrollBench.pageViewRecycled(pageID)
        #endif
        pageID = newID
        cancelHoldTimer()
        interaction.reset(pageID: newID)
        panLast = nil
        penIsEraser = false
        spaceHeld = false
        drawnBackgroundScale = nil
        isScrolling = false
        bgImageDecoding = false
        failureCount = 0
        retryAfter = .distantPast
        editingID = nil
        if textView != nil { editor?.textStyle.isEditing = false }
        textView?.removeFromSuperview()
        textView = nil
        needsDisplay = true
    }

    /// Thu hồi: huỷ yêu cầu render của view rồi xoá mọi trạng thái tạm.
    func recycleForPool() { prepareForReuse(pageID: pageID) }

    // MARK: - Mouse / pen

    private func pressure(of event: NSEvent) -> CGFloat {
        guard editor?.usePressure ?? true, event.subtype == .tabletPoint else { return 1 }
        return pressureCurve.widthFactor(forPressure: Double(event.pressure))
    }

    // MARK: Hold-to-snap timer

    private var holdTimer: Timer?
    private var scheduledHoldToken = -1

    /// Hẹn một timer một lần khi `holdToken` đổi (nét vừa nhúc nhích); đứng yên đủ `holdDelay` thì nắn hình.
    private func syncHoldTimer() {
        let token = interaction.holdToken
        guard token != scheduledHoldToken else { return }
        cancelHoldTimer()
        scheduledHoldToken = token
        let t = Timer(timeInterval: CanvasInteraction.holdDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.holdTimer = nil
                self.redraw(self.interaction.holdElapsed(token: token))
            }
        }
        RunLoop.main.add(t, forMode: .common)
        holdTimer = t
    }

    private func cancelHoldTimer() {
        holdTimer?.invalidate()
        holdTimer = nil
        scheduledHoldToken = -1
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
        let tool = activeTool
        if tool == .hand {
            panLast = event.locationInWindow
            NSCursor.closedHand.set()
            return
        }
        if tool == .pen || tool == .highlighter || tool == .shape {
            NSEvent.isMouseCoalescingEnabled = false   // lấy đủ mẫu từ bút → nét mượt hơn
        }
        interaction.viewScale = magnification
        redraw(interaction.down(at: p, pressure: pressure(of: event), modifiers: event.modifierFlags,
                                clickCount: event.clickCount, tool: tool))
        syncHoldTimer()
    }

    override func mouseDragged(with event: NSEvent) {
        if let last = panLast {
            pan(to: event.locationInWindow, from: last)
            panLast = event.locationInWindow
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        interaction.shiftHeld = event.modifierFlags.contains(.shift)
        redraw(interaction.dragged(to: p, pressure: pressure(of: event)))
        syncHoldTimer()
    }

    override func mouseUp(with event: NSEvent) {
        NSEvent.isMouseCoalescingEnabled = true
        if panLast != nil {
            panLast = nil
            window?.invalidateCursorRects(for: self)
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        cancelHoldTimer()
        interaction.shiftHeld = event.modifierFlags.contains(.shift)
        redraw(interaction.up(at: p, modifiers: event.modifierFlags))
    }

    /// Vùng (toạ độ trang = toạ độ view) cần vẽ lại; `.infinite` = cả view.
    private func redraw(_ r: CGRect?) {
        guard let r, !r.isNull else { return }
        if r.isInfinite { needsDisplay = true } else { setNeedsDisplay(r) }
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
                               options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func cursorUpdate(with event: NSEvent) {
        applyCanvasCursor(currentCursor(), atWindowPoint: event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        interaction.viewScale = magnification
        hoverCorner = activeTool == .lasso ? interaction.scaleCorner(at: convert(event.locationInWindow, from: nil)) : nil
        // Chuột ở trên thanh công cụ/viên số trang nổi: con trỏ mũi tên, không vẽ hover dưới chrome.
        guard applyCanvasCursor(currentCursor(), atWindowPoint: event.locationInWindow) != .other else {
            redraw(interaction.hover(at: nil, tool: activeTool))
            return
        }
        redraw(interaction.hover(at: convert(event.locationInWindow, from: nil), tool: activeTool))
    }

    override func mouseExited(with event: NSEvent) {
        hoverCorner = nil
        redraw(interaction.hover(at: nil, tool: activeTool))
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
        if let c = liveHoverCorner() { return ScaleCursor.cursor(for: c) }
        switch activeTool {
        case .pen, .highlighter, .shape, .lasso: return .crosshair
        case .eraser: return Self.dotCursor
        case .text: return .iBeam
        case .hand: return .openHand
        }
    }

    /// Không đăng ký cursor rect (xem CanvasCursor.swift): chỉ cập nhật con trỏ ngay khi đổi công cụ/Space.
    override func resetCursorRects() {
        guard panLast == nil, let p = currentMouseWindowPoint,
              visibleRect.contains(convert(p, from: nil)) else { return }
        applyCanvasCursor(currentCursor(), atWindowPoint: p)
    }

    #if DEBUG || INKNOTE_PROBE
    /// SNAP: đặt góc hover như khi chuột ở `p` (toạ độ trang/thế giới) và cho biết con trỏ hiện tại có phải con trỏ góc không.
    func debugHoverCorner(at p: CGPoint) { hoverCorner = interaction.scaleCorner(at: p) }
    var debugCursorIsScale: Bool { liveHoverCorner() != nil }
    #endif

    /// Góc phóng đang rê chuột lên, chỉ khi còn hợp lệ: công cụ lasso, vùng chọn còn trên trang/bảng này và ô góc còn đó.
    private func liveHoverCorner() -> CanvasInteraction.Corner? {
        guard activeTool == .lasso, let c = hoverCorner, let sel = editor?.selection, sel.pageID == pageID,
              let b = interaction.selectionDisplayBounds(), interaction.scaleHandleRects(for: b)?[c] != nil else { return nil }
        return c
    }

    /// Bỏ góc đã cũ (đổi công cụ, bỏ chọn, zoom...) và làm mới con trỏ không cần chờ chuột di chuyển.
    private func refreshHoverCorner() {
        guard hoverCorner != nil, liveHoverCorner() == nil else { return }
        hoverCorner = nil
        window?.invalidateCursorRects(for: self)
    }

    func setNeedsRedraw(_ rect: CGRect?) {
        refreshHoverCorner()
        if let rect { setNeedsDisplay(rect) } else { needsDisplay = true }
    }

    func toolChanged() {
        cancelHoldTimer()
        hoverCorner = nil
        window?.invalidateCursorRects(for: self)
        redraw(interaction.hover(at: nil, tool: activeTool))
    }

    override func tabletProximity(with event: NSEvent) {
        penIsEraser = event.isEnteringProximity && event.pointingDeviceType == .eraser
        window?.invalidateCursorRects(for: self)
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        guard let editor else { return super.keyDown(with: event) }
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        if mods.isEmpty, event.keyCode == 49 {   // space: giữ để cuộn
            if !spaceHeld {
                spaceHeld = true
                window?.invalidateCursorRects(for: self)
            }
            return
        }
        if CanvasKeys.handle(event, editor: editor) { return }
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

    // MARK: - Text

    func beginTextEditing(existing: PageElement?, at p: CGPoint) {
        guard let editor, let page else { return }
        if let el = existing, case .text(let tc) = el.content {
            editingContent = tc
            editingID = el.id
            editingFrame = el.frame
        } else {
            editingContent = editor.textDefaults
            editingContent.string = ""
            editingID = UUID()
            let w = max(120, min(180, page.size.width - p.x - 24))
            let h = TextMetrics.contentHeight(editingContent, width: w)
            editingFrame = CGRect(x: max(8, min(p.x, page.size.width - w - 8)), y: max(4, p.y - h / 2), width: w, height: h)
        }

        let tv = RichTextView(frame: editingFrame)
        RichTextEditing.configure(tv, content: editingContent, zoom: 1, paper: page.paperColor.nsColor, insertionColor: Theme.NS.accent)
        tv.resizeHandle = makeResizeHandle()
        RichTextEditing.layout(tv, textFrame: editingFrame, scale: 1, pointSize: 1 / magnification)
        tv.delegate = self
        tv.styleHandler = { [weak self] change in self?.editor?.applyTextStyle(change) }
        applyTextBorderColor(tv)

        addSubview(tv)
        textView = tv
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        styleSync.flush()
        setNeedsDisplay(tv.frame.insetBy(dx: -chromeSlop, dy: -chromeSlop))
    }

    /// Tay nắm góc của ô soạn: view riêng trên text view (không lấy focus của text view → không chốt chữ).
    /// Kéo = đổi cỡ trực tiếp; khung mới được chốt cùng nội dung (một bước hoàn tác).
    private func makeResizeHandle() -> TextResizeHandleView {
        let h = TextResizeHandleView()
        h.onResize = { [weak self] f, old in
            guard let self, let tv = self.textView else { return }
            self.editingFrame = f
            self.setNeedsDisplay(old.union(tv.frame).insetBy(dx: -self.chromeSlop, dy: -self.chromeSlop))
        }
        return h
    }

    /// Lề vẽ lại quanh ô soạn: nửa tay nắm (5 pt màn hình) + khử răng cưa, đổi theo độ phóng.
    private var chromeSlop: CGFloat { max(16, 8 / magnification) }

    // MARK: Style (PageCanvasHost)

    func applyTextStyle(_ change: TextStyleChange) -> Bool {
        guard let tv = textView else { return false }
        tv.unmarkText()
        editingContent = RichTextEditing.apply(change, to: tv, box: editingContent, zoom: 1)
        syncTextBox()
        styleSync.flush()
        return true
    }

    /// Đồng bộ khung hộp theo nội dung (chỉ cao thêm, đo bằng layout manager) sau mỗi lần gõ / đổi kiểu.
    private func syncTextBox() {
        guard let tv = textView else { return }
        let old = tv.frame
        editingFrame = RichTextEditing.typingFrame(tv, current: editingFrame, scale: 1)
        RichTextEditing.layout(tv, textFrame: editingFrame, scale: 1, pointSize: 1 / magnification)
        setNeedsDisplay(old.union(tv.frame).insetBy(dx: -chromeSlop, dy: -chromeSlop))
    }

    /// Thanh tuỳ chọn: tính kiểu trộn ngay khi đổi vùng chọn, gom lại (debounce) khi đang gõ.
    private lazy var styleSync = EditingStyleSync { [weak self] in self?.pushTextStyleState() }

    private func pushTextStyleState() {
        guard let tv = textView, let editor else { return }
        editor.textStyle.isEditing = true
        editor.textStyle.setIfChanged(current: RichTextEditing.mixedStyle(of: tv, box: editingContent, zoom: 1),
                                      align: editingContent.align)
    }

    func textDidChange(_ notification: Notification) {
        syncTextBox()
        styleSync.textChanged()
    }
    func textViewDidChangeSelection(_ notification: Notification) { styleSync.selectionChanged() }

    /// `layer.borderColor` là CGColor đã phân giải một lần → phải gán lại khi giao diện sáng/tối đổi.
    private func applyTextBorderColor(_ tv: NSTextView? = nil) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let t = tv ?? textView { RichTextEditing.setBorderColor(t, Theme.NS.accent) }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTextBorderColor()
    }


    func commitTextEditing() {
        guard let tv = textView, let id = editingID else { return }
        tv.unmarkText()   // chốt chữ IME đang soạn (Telex…) trước khi đọc storage
        textView = nil
        editingID = nil
        let content = RichTextEditing.content(of: tv, box: editingContent, zoom: 1)
        let frame = content.fittedFrame(editingFrame)
        let oldFrame = tv.frame
        tv.delegate = nil
        if let ts = tv.textStorage { tv.undoManager?.removeAllActions(withTarget: ts) }
        tv.undoManager?.removeAllActions(withTarget: tv)
        tv.removeFromSuperview()
        editor?.textStyle.isEditing = false
        editor?.commitText(on: pageID, id: id, content: content, frame: frame)
        editor?.refreshTextStyleState()
        setNeedsDisplay(frame.union(oldFrame).insetBy(dx: -chromeSlop, dy: -chromeSlop))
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
