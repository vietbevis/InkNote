import AppKit
import Combine
import QuartzCore
import InkNoteCore
import SwiftUI

/// Bảng trắng vô hạn trong SwiftUI.
struct WhiteboardCanvas: NSViewRepresentable {
    let editor: NotebookEditor
    /// Dải trên cùng bị thanh công cụ nổi che (theo số hàng của thanh).
    var topInset: CGFloat

    func makeNSView(context: Context) -> WhiteboardView {
        #if DEBUG
        ViewBuildProbe.canvases += 1
        #endif
        let v = WhiteboardView(editor: editor)
        v.topInset = topInset
        return v
    }
    func updateNSView(_ nsView: WhiteboardView, context: Context) {
        if nsView.topInset != topInset { nsView.topInset = topInset }
    }
    static func dismantleNSView(_ nsView: WhiteboardView, coordinator: ()) { nsView.detach() }
}

/// View cỡ khung nhìn cho bảng trắng. Toạ độ thế giới = toạ độ của trang duy nhất (không giới hạn);
/// `camera` ánh xạ thế giới → view. `draw` chỉ chép tile đã render sẵn (cũ/thô hơn cũng được) rồi vẽ vector
/// các vùng vừa đổi + nét đang vẽ — không bao giờ render tile trên main thread.
final class WhiteboardView: NSView, NSTextViewDelegate, PageCanvasHost {
    let pageID: UUID
    weak var editor: NotebookEditor?
    private(set) var camera = Camera()
    private let interaction: CanvasInteraction
    private let store = BoardTileStore()
    private var pending = PendingRegions()
    /// Cấp tile đang dùng — chỉ đổi sau khi phóng/thu yên 250 ms.
    private var tileLevel = 0
    private var snapshot: BoardSnapshot?
    private var seenRevision: Int
    private var cameraReady = false
    private var savedCamera: Camera?
    /// Camera vừa được `fit` theo nội dung (chưa bị người dùng cuộn/phóng) — dải trên đổi thì fit lại.
    private var fittedCamera: Camera?
    /// Dải trên cùng bị thanh công cụ che; đổi khi thanh chuyển một ↔ hai hàng (đổi cỡ cửa sổ).
    var topInset: CGFloat = ToolbarLayout.topInset(.two) {
        didSet {
            guard topInset != oldValue, cameraReady, let fitted = fittedCamera, fitted == camera else { return }
            // Chưa ai đụng vào camera từ lần fit trước (thường là lúc mở bảng): fit lại theo dải mới.
            if fitToContent() { publishViewport(); scheduleTileUpdate(); needsDisplay = true }
        }
    }
    private var tileUpdateScheduled = false
    private var lastZoomPercent = -1
    private var cancellable: AnyCancellable?
    private lazy var levelDebounce = Debouncer(delay: 0.25) { [weak self] in self?.zoomSettled() }
    private lazy var cameraSaveDebounce = Debouncer(delay: 0.8) { [weak self] in self?.persistCamera() }
    /// Vận tốc pan gần đây → kế hoạch tile lệch về phía trước.
    private var panVelocity = PanVelocityTracker()
    /// Pan dừng: lập lại kế hoạch với vận tốc 0 (lề cân hai phía).
    private lazy var panSettle = Debouncer(delay: 0.15) { [weak self] in self?.scheduleTileUpdate() }

    // Nhập liệu
    private var panLast: CGPoint?
    private var spaceHeld = false
    private var penIsEraser = false
    private let pressureCurve = PressureCurve()
    private var trackingArea: NSTrackingArea?
    /// Góc phóng đang rê chuột lên (đổi con trỏ).
    private var hoverCorner: CanvasInteraction.Corner?

    // Soạn chữ: NSTextView nằm trong `textHost` có bounds = vùng thế giới đang nhìn → toạ độ, cỡ chữ của ô soạn
    // là toạ độ/cỡ thế giới (như sổ tay), được phóng bằng bounds. Pan/zoom chốt chữ.
    private var textView: NSTextView?
    private var textHost: TextEditingHostView?
    #if DEBUG
    var editingTextView: NSTextView? { textView }

    /// Driver chụp: đặt độ phóng rồi đưa `world` vào giữa khung nhìn.
    func debugSetZoom(_ z: CGFloat, showing world: CGRect) {
        zoom(by: z / camera.zoom, at: viewCenter)
        let c = camera.worldToView(CGPoint(x: world.midX, y: world.midY))
        pan(by: CGSize(width: viewCenter.x - c.x, height: viewCenter.y - c.y))
    }
    #endif
    #if DEBUG || INKNOTE_PROBE
    /// Đo pan (`BoardPanBench`): độ phủ tile của khung nhìn ở khung hình vừa vẽ.
    struct TileCoverage {
        var fresh = 0, stale = 0, placeholder = 0, blank = 0
        /// Ô trống (chỉ thấy giấy) mà thật ra có nội dung = "nháy trắng" người dùng thấy.
        var blankWithContent = 0
        var level = 0
    }

    var debugCamera: Camera { camera }
    func debugPan(by d: CGSize) { pan(by: d) }
    func debugZoom(to z: CGFloat) { zoom(by: z / camera.zoom, at: viewCenter) }
    /// Đặt độ phóng rồi đưa điểm thế giới `p` vào giữa khung nhìn.
    func debugCenter(_ p: CGPoint, zoom z: CGFloat) {
        debugZoom(to: z)
        let c = camera.worldToView(p)
        pan(by: CGSize(width: viewCenter.x - c.x, height: viewCenter.y - c.y))
    }

    func debugTileCoverage() -> TileCoverage {
        var c = TileCoverage()
        guard let editor, let page else { return c }
        let world = camera.visibleWorldRect(viewSize: bounds.size)
        var level = tileLevel
        var keys = TileMath.tiles(covering: world, level: level)
        if keys.isEmpty || keys.count > 2 * Self.requestCap {
            level = TileMath.level(forZoom: camera.zoom, backingScale: backingScale)
            keys = TileMath.tiles(covering: world, level: level)
        }
        c.level = level
        for k in keys {
            if let t = store.tile(k) {
                if t.stale { c.stale += 1 } else { c.fresh += 1 }
            } else if !store.placeholders(for: k).isEmpty {
                c.placeholder += 1
            } else {
                c.blank += 1
                let r = TileMath.worldRect(of: k).intersection(world)
                if !editor.strokeIndices(on: pageID, in: r).isEmpty
                    || page.elements.contains(where: { $0.visualBounds.intersects(r) }) {
                    c.blankWithContent += 1
                }
            }
        }
        return c
    }
    #endif
    private var editingID: UUID?
    private var editingContent = TextContent(string: "", fontSize: 16, color: .ink)
    private var editingFrame = CGRect.zero

    /// Vùng vector lớn hơn ngưỡng này (số nét) thì không vẽ đè — giữ tile cũ cho tới khi tile mới về.
    private static let overlayStrokeCap = 6000
    /// Không xin tile khi số tile phủ khung nhìn vượt ngưỡng (đang thu nhỏ, chờ đổi cấp).
    private static let requestCap = 400

    init(editor: NotebookEditor) {
        self.editor = editor
        let pid = editor.notebook.pages.first?.id ?? UUID()
        pageID = pid
        interaction = CanvasInteraction(editor: editor, pageID: pid)
        seenRevision = editor.revision(of: pid)
        savedCamera = editor.boardCamera
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        // macOS 14: NSView mặc định KHÔNG cắt theo bounds — vùng vẽ lại lấn ra ngoài sẽ vẽ giấy đè lên
        // thanh trên cùng (che nút "Thư viện"). Bảng không nằm trong scroll view nên phải tự cắt.
        clipsToBounds = true
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        interaction.onBeginTextEditing = { [weak self] el, p in self?.beginTextEditing(existing: el, at: p) }
        registerForDraggedTypes([.fileURL, .png, .tiff])
        editor.register(self)
        cancellable = editor.commands.sink { [weak self] cmd in self?.handle(cmd) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var page: Page? { editor?.page(pageID) }
    private var backingScale: CGFloat { window?.backingScaleFactor ?? 2 }

    private var activeTool: Tool {
        if spaceHeld { return .hand }
        if penIsEraser { return .eraser }
        return editor?.tool ?? .pen
    }

    /// Gỡ khỏi editor: huỷ tile đang render. (Camera đã được chốt khi editor đóng: `close()` →
    /// `endAllTextEditing()` → `commitTextEditing()` của view này, trước lần lưu đồng bộ.)
    func detach() {
        // Cửa sổ đóng/view bị thu hồi mà editor chưa đóng: chốt chữ đang nhập và camera trước khi bỏ view.
        if let editor, !editor.isClosed {
            commitTextEditing()
            editor.flushBoardCamera(sync: true)
        }
        NSEvent.isMouseCoalescingEnabled = true
        cancellable = nil
        editor?.unregister(pageID: pageID)
        store.removeAll()
    }

    // MARK: - Camera

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let h = textHost { h.frame = bounds; h.showWorld(camera.viewToWorld(bounds)) }
        if !cameraReady, newSize.width > 50, newSize.height > 50 { setupInitialCamera() }
        publishViewport()
        scheduleTileUpdate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Nếu SwiftUI không bao giờ gọi setFrameSize (khung đúng bằng kích thước khởi tạo): dựng camera ở đây.
        if !cameraReady, bounds.width > 50, bounds.height > 50 { setupInitialCamera() }
        tileLevel = TileMath.level(forZoom: camera.zoom, backingScale: backingScale)
        scheduleTileUpdate()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        zoomSettled()
    }

    private func setupInitialCamera() {
        cameraReady = true
        if let saved = savedCamera {
            camera = saved
        } else if !fitToContent() {
            camera = Camera(offset: CGPoint(x: -40, y: -40), zoom: 1)
        }
        tileLevel = TileMath.level(forZoom: camera.zoom, backingScale: backingScale)
        publishViewport()
        needsDisplay = true
    }

    private func cameraChanged(zoomed: Bool) {
        if textView != nil { commitTextEditing() }
        if zoomed { levelDebounce.trigger() }
        interaction.viewScale = camera.zoom   // cuộn/pinch khi chuột đứng yên: tay nắm/vùng hover phải theo zoom mới
        cameraSaveDebounce.trigger()
        prunePending()
        publishViewport()
        scheduleTileUpdate()
        needsDisplay = true
    }

    /// Tâm khung nhìn + % phóng cho editor (chỉ gán khi đổi để không làm SwiftUI vẽ lại thừa).
    private func publishViewport() {
        guard let editor else { return }
        editor.viewportCenter = camera.viewToWorld(CGPoint(x: bounds.midX, y: bounds.midY))
        let pct = Int((camera.zoom * 100).rounded())
        if pct != lastZoomPercent {
            lastZoomPercent = pct
            // Có thể đang trong lượt layout của SwiftUI: đăng giá trị ở vòng runloop sau.
            let z = camera.zoom
            DispatchQueue.main.async { [weak editor] in editor?.zoom = z }
        }
    }

    private func zoomSettled() {
        let level = TileMath.level(forZoom: camera.zoom, backingScale: backingScale)
        if level != tileLevel { tileLevel = level }
        scheduleTileUpdate()
        needsDisplay = true
    }

    private func persistCamera() {
        guard cameraReady, let editor, savedCamera != camera else { return }
        savedCamera = camera
        editor.setBoardCamera(camera)   // camera.json riêng: không đánh dấu sổ dirty
        editor.flushBoardCamera()
    }

    private func zoom(by f: CGFloat, at viewPoint: CGPoint) {
        guard f.isFinite, f > 0 else { return }
        let before = camera.zoom
        camera.zoom(by: f, anchor: viewPoint)
        if camera.zoom != before { panVelocity.reset(); cameraChanged(zoomed: true) }
    }

    private func pan(by d: CGSize) {
        guard d.width != 0 || d.height != 0 else { return }
        camera.pan(byViewDelta: d)
        // Khung nhìn dời ngược chiều nội dung: −d (view) = −d/zoom (thế giới).
        panVelocity.add(CGVector(dx: -d.width / camera.zoom, dy: -d.height / camera.zoom), at: CACurrentMediaTime())
        panSettle.trigger()
        cameraChanged(zoomed: false)
    }

    private var viewCenter: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }

    private func handle(_ cmd: CanvasCommand) {
        switch cmd {
        case .zoomIn: zoom(by: 1.25, at: viewCenter)
        case .zoomOut: zoom(by: 1 / 1.25, at: viewCenter)
        case .actualSize: zoom(by: 1 / camera.zoom, at: viewCenter)
        case .fitWidth: fitContent()
        case .scrollToPage: break
        }
    }

    /// Fit camera theo khung nội dung, chừa dải trên cho thanh công cụ. false = trang trống.
    @discardableResult
    private func fitToContent() -> Bool {
        guard let page, let b = PageRenderer.contentBounds(of: page) else { return false }
        camera.fit(b, viewSize: bounds.size, topInset: topInset)
        fittedCamera = camera
        return true
    }

    private func fitContent() {
        if !fitToContent() { camera = Camera(offset: CGPoint(x: -40, y: -40), zoom: 1) }
        cameraChanged(zoomed: true)
    }

    // MARK: - Tiles

    override func viewDidUnhide() {
        super.viewDidUnhide()
        scheduleTileUpdate()
    }

    /// Gộp mọi yêu cầu cập nhật tile trong một vòng runloop.
    private func scheduleTileUpdate() {
        guard !tileUpdateScheduled else { return }
        tileUpdateScheduled = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.tileUpdateScheduled = false
                self.updateTiles()
            }
        }
    }

    private func updateTiles() {
        // Ẩn (tab nền): không xin tile; hiện lại thì `viewDidUnhide` xin lại.
        guard let editor, let page, window != nil, !isHiddenOrHasHiddenAncestor, cameraReady,
              bounds.width > 0, bounds.height > 0 else { return }
        #if DEBUG
        // Lưới an toàn cho cảnh `keep`: guard ở trên đã chặn, khác 0 = bảng trắng ẩn lại làm việc tile.
        if isHiddenOrHasHiddenAncestor { ViewBuildProbe.hiddenTileUpdates += 1 }
        #endif
        #if DEBUG || INKNOTE_PROBE
        let probeStart = RenderProbe.now()
        defer { BoardPanBench.updatedTiles(ms: RenderProbe.now() - probeStart) }
        #endif
        // Đang vẽ/tẩy/kéo: không dựng snapshot giữa cử chỉ (lớp vector lo phần đang đổi); xin lại khi thả.
        guard !interaction.isBusy else { return }
        let rev = editor.revision(of: pageID)
        if snapshot?.version != rev {
            snapshot = BoardSnapshot(page: page, index: editor.spatialIndex(on: pageID), assets: editor.assets, version: rev)
        }
        guard let snapshot else { return }
        let visible = camera.visibleWorldRect(viewSize: bounds.size)
        // Khung nhìn + lề render trước (lệch theo hướng pan) ở cấp mịn, cộng nền thô phủ rộng hơn
        // (pan nhanh / thu nhỏ đột ngột: phần vừa lộ ra có ảnh mờ thay vì giấy trắng).
        let plan = TilePlanner.plan(visible: visible, level: tileLevel,
                                    idealLevel: TileMath.level(forZoom: camera.zoom, backingScale: backingScale),
                                    velocity: panVelocity.velocity(at: CACurrentMediaTime()), config: tilePlanConfig)
        guard !plan.requests.isEmpty else { return }
        store.request(plan.requests, keep: plan.retain, snapshot: snapshot) { [weak self] k in self?.tileArrived(k) }
        // Cấp khác giao khung nhìn (vừa đổi cấp) = ảnh thay thế tới khi cấp mới về.
        store.retainOnly(plan.retain, keepingOtherLevelsIntersecting: visible)
    }

    /// Cấu hình lập kế hoạch tile: lề mịn bị giới hạn để tổng tile được xin (mịn + nền thô) chỉ chiếm ~60% cache —
    /// không render tile rồi lại bị LRU bỏ ngay trước khi kịp dùng.
    private lazy var tilePlanConfig: TilePlanner.Config = {
        var c = TilePlanner.Config()
        c.visibleCap = Self.requestCap
        c.fineBudget = max(64, store.capacityTiles * 6 / 10 - c.backdropCap)
        return c
    }()

    /// Bỏ các vùng chờ mà tile phủ chúng (trong khung nhìn) đã mới — kể cả khi chúng vừa trượt vào khung nhìn.
    private func prunePending() {
        let visible = camera.visibleWorldRect(viewSize: bounds.size)
        let store = self.store
        pending.prune(level: tileLevel, visible: visible) { key, version in
            guard let t = store.tile(key) else { return false }
            return !t.stale && t.version >= version
        }
    }

    private func tileArrived(_ k: TileKey) {
        prunePending()
        let r = camera.worldToView(TileMath.worldRect(of: k))
        if r.intersects(bounds) { setNeedsDisplay(r.insetBy(dx: -1, dy: -1)) }
    }

    // MARK: - PageCanvasHost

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
        syncRevision(dirty: rect)
        if let rect, !rect.isInfinite {
            redraw(rect)
        } else {
            needsDisplay = true
        }
    }

    /// Nội dung đổi (revision tăng): đánh dấu tile cũ, ghi vùng vector chờ, xin tile mới.
    private func syncRevision(dirty rect: CGRect?) {
        guard let editor else { return }
        let rev = editor.revision(of: pageID)
        guard rev != seenRevision else { return }
        seenRevision = rev
        if let rect, !rect.isInfinite, !rect.isNull {
            store.invalidate(worldRect: rect)
            pending.add(rect, version: rev)
        } else {
            store.invalidate(worldRect: .infinite)
        }
        scheduleTileUpdate()
    }

    func toolChanged() {
        cancelHoldTimer()
        hoverCorner = nil
        window?.invalidateCursorRects(for: self)
        redraw(interaction.hover(at: nil, tool: activeTool))
    }

    /// Vùng thế giới cần vẽ lại (hover, lasso, nét đang vẽ...); `.infinite` = cả view.
    /// Không bao giờ suy ra vùng thay đổi nội dung từ đây: editor luôn báo qua `setNeedsRedraw`.
    private func redraw(_ r: CGRect?) {
        guard let r, !r.isNull else { return }
        if r.isInfinite { needsDisplay = true; return }
        setNeedsDisplay(camera.worldToView(r).insetBy(dx: -2, dy: -2))
    }

    // MARK: - Drawing

    override func draw(_ rawDirtyRect: NSRect) {
        // AppKit có thể đưa dirtyRect lấn ra ngoài bounds (vd. cả cửa sổ, gồm 48 pt thanh trên cùng): luôn cắt.
        let dirtyRect = rawDirtyRect.intersection(bounds)
        guard !dirtyRect.isEmpty, let editor, let page, let ctx = NSGraphicsContext.current?.cgContext else { return }
        #if DEBUG || INKNOTE_PROBE
        let probeStart = RenderProbe.now()
        defer { BoardPanBench.drew(ms: RenderProbe.now() - probeStart,
                                   fraction: Double(dirtyRect.width * dirtyRect.height / max(bounds.width * bounds.height, 1))) }
        #endif
        ctx.clip(to: dirtyRect)
        syncRevision(dirty: nil)   // đổi mà không qua setNeedsRedraw (hiếm): coi cả bảng là cũ
        let style: PaperStyle
        if case .paper(let s) = page.background { style = s } else { style = .blank }
        let world = camera.viewToWorld(dirtyRect)

        // 1–2. Giấy + hoạ tiết (toạ độ view)
        BoardPattern.draw(style, color: page.paperColor, camera: camera, viewRect: dirtyRect, in: ctx)
        // 3. Tile
        drawTiles(in: ctx, world: world)
        // 4. Vùng vừa đổi + vùng đang thao tác (di chuyển/đổi cỡ/soạn chữ): vẽ vector đè lên tile
        let opts = liveOptions(editor: editor)
        for r in pending.regions(intersecting: world) {
            drawVector(page, region: r, dirtyRect: dirtyRect, style: style, options: opts, capped: true, in: ctx)
        }
        for r in liveRegions(editor: editor, page: page) where r.intersects(world) {
            drawVector(page, region: r, dirtyRect: dirtyRect, style: style, options: opts, capped: false, in: ctx)
        }
        // 5. Nét đang vẽ, lasso, vùng chọn, vòng tẩy
        ctx.saveGState()
        ctx.concatenate(camera.transform)
        drawInteraction(in: ctx, world: world, editor: editor)
        ctx.restoreGState()
    }

    private func drawTiles(in ctx: CGContext, world: CGRect) {
        let bs = backingScale
        var level = tileLevel
        var keys = TileMath.tiles(covering: world, level: level)
        if keys.isEmpty || keys.count > 2 * Self.requestCap {
            level = TileMath.level(forZoom: camera.zoom, backingScale: bs)
            keys = TileMath.tiles(covering: world, level: level)
        }
        ctx.saveGState()
        ctx.interpolationQuality = .medium
        for k in keys {
            if let t = store.tile(k) {
                blit(t.image, world: TileMath.worldRect(of: k), bs: bs, in: ctx)
            } else {
                for p in store.placeholders(for: k) {
                    guard let img = p.image.cropping(to: p.sourceRect.integral) else { continue }
                    blit(img, world: p.worldRect, bs: bs, in: ctx)
                }
            }
        }
        ctx.restoreGState()
    }

    /// Chép ảnh vào khung (toạ độ view) đã làm tròn theo pixel thiết bị — các tile liền nhau không hở khe.
    private func blit(_ img: CGImage, world: CGRect, bs: CGFloat, in ctx: CGContext) {
        let v = camera.worldToView(world)
        func s(_ x: CGFloat) -> CGFloat { (x * bs).rounded() / bs }
        let r = CGRect(x: s(v.minX), y: s(v.minY), width: s(v.maxX) - s(v.minX), height: s(v.maxY) - s(v.minY))
        guard r.width > 0, r.height > 0 else { return }
        PageRenderer.drawImageFlipped(img, in: r, ctx)
    }

    /// Tuỳ chọn vẽ dùng cho mọi lớp vector: phần đang di chuyển/đổi cỡ/soạn chữ.
    private func liveOptions(editor: NotebookEditor) -> RenderOptions {
        var o = RenderOptions()
        o.clipToPage = false
        o.drawBackground = false
        o.allowSynchronousPDF = false
        o.allowSynchronousImages = false
        o.onImageMiss = { [weak self] name, mp in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.decodeMissingImage(name, maxPixel: mp) } }
        }
        o.scale = camera.zoom * backingScale
        o.minStrokeScreenSize = 0.75
        o.simplifyBelowScreenSize = 6
        if let sel = editor.selection, sel.pageID == pageID {
            switch interaction.phase {
            case .move:
                o.movingIDs = sel.allIDs
                o.moveOffset = interaction.moveOffset
            case .scale:
                o.movingIDs = sel.allIDs
                o.selectionScale = interaction.selectionScale
            default: break
            }
        }
        if let r = interaction.resizeOverride { o.overrideFrames[r.id] = r.frame }
        if let editingID { o.hiddenIDs.insert(editingID) }
        return o
    }

    /// Ảnh chưa có trong cache: giải mã nền (không trùng lặp), xong thì vẽ lại; trong lúc chờ vẽ ô xám.
    private func decodeMissingImage(_ name: String, maxPixel: CGFloat) {
        guard let assets = editor?.assets else { return }
        assets.requestDecode(name, maxPixel: maxPixel) { [weak self] in self?.needsDisplay = true }
    }

    /// Vùng (thế giới) phải vẽ lại dạng vector vì tile còn chứa nội dung cũ: chỗ cũ + chỗ mới khi kéo/đổi cỡ, khung chữ đang soạn.
    private func liveRegions(editor: NotebookEditor, page: Page) -> [CGRect] {
        var out: [CGRect] = []
        let pad = 6 / camera.zoom
        if case .move = interaction.phase, let b = editor.selectionVisualBounds() {
            let d = interaction.moveOffset
            out.append(b.union(b.offsetBy(dx: d.width, dy: d.height)).insetBy(dx: -pad, dy: -pad))
        }
        if case .scale = interaction.phase, let sc = interaction.selectionScale, let b = editor.selectionVisualBounds() {
            // Chỗ cũ + chỗ mới (kèm lề cho bề dày nét/nhãn phần trăm) để tile cũ không để lại bóng.
            out.append(b.union(b.applying(sc.transform)).insetBy(dx: -pad - 40 / camera.zoom, dy: -pad - 40 / camera.zoom))
        }
        if let r = interaction.resizeOverride {
            let old = page.elements.first { $0.id == r.id }?.visualBounds ?? r.frame
            let new = page.elements.first { $0.id == r.id }.map { PageElement.visualBounds($0.content, frame: r.frame) } ?? r.frame
            out.append(old.union(new).insetBy(dx: -pad, dy: -pad))
        }
        if let editingID, let el = page.elements.first(where: { $0.id == editingID }) {
            out.append(el.visualBounds.insetBy(dx: -pad, dy: -pad))
        }
        return out
    }

    private func drawVector(_ page: Page, region: CGRect, dirtyRect: CGRect, style: PaperStyle,
                            options: RenderOptions, capped: Bool, in ctx: CGContext) {
        guard let editor else { return }
        let vr = camera.worldToView(region).intersection(dirtyRect).integral
        guard !vr.isNull, vr.width > 0, vr.height > 0 else { return }
        let worldClip = camera.viewToWorld(vr)
        var o = options
        var query = worldClip
        if !o.movingIDs.isEmpty {
            query = query.union(worldClip.offsetBy(dx: -o.moveOffset.width, dy: -o.moveOffset.height))
            if o.selectionScale != nil {
                query = query.union(worldClip.applying(o.movingTransform.inverted()).insetBy(dx: -24, dy: -24))
            }
        }
        let indices = editor.strokeIndices(on: pageID, in: query)
        if capped && indices.count > Self.overlayStrokeCap { return }
        o.visibleStrokeIndices = indices
        o.clip = worldClip
        ctx.saveGState()
        ctx.clip(to: vr)
        BoardPattern.draw(style, color: page.paperColor, camera: camera, viewRect: vr, in: ctx)
        ctx.concatenate(camera.transform)
        PageRenderer.drawPage(page, in: ctx, assets: editor.assets, options: o)
        ctx.restoreGState()
    }

    private func drawInteraction(in ctx: CGContext, world: CGRect, editor: NotebookEditor) {
        let z = camera.zoom
        if let live = interaction.live, !live.points.isEmpty {
            let g = live.geometry
            if live.kind == .highlighter {
                PageRenderer.beginHighlighterLayer(ctx, clip: world)
                PageRenderer.draw(g, kind: live.kind, color: interaction.liveColor, in: ctx)
                PageRenderer.endHighlighterLayer(ctx)
            } else {
                PageRenderer.draw(g, kind: live.kind, color: interaction.liveColor, in: ctx)
            }
        }
        let lasso = interaction.lassoPath
        if lasso.count > 1 {
            ctx.saveGState()
            ctx.setStrokeColor(Theme.NS.accent.cgColor)
            ctx.setLineWidth(1.2 / z)
            ctx.setLineDash(phase: 0, lengths: [4 / z, 3 / z])
            ctx.addLines(between: lasso)
            ctx.strokePath()
            ctx.restoreGState()
        }
        if let b = interaction.selectionDisplayBounds() {
            ctx.saveGState()
            ctx.setStrokeColor(Theme.NS.accent.cgColor)
            ctx.setLineWidth(1 / z)
            ctx.setLineDash(phase: 0, lengths: [5 / z, 3 / z])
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
            ScaleLabel.draw(interaction: interaction, displayBounds: b, in: ctx, zoom: z, visible: camera.viewToWorld(bounds))
        }
        if activeTool == .eraser, let h = interaction.hoverPoint {
            let r = editor.eraserSize / 2
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.gray.cgColor)
            ctx.setLineWidth(1 / z)
            ctx.strokeEllipse(in: CGRect(x: h.x - r, y: h.y - r, width: r * 2, height: r * 2))
            ctx.restoreGState()
        }
    }

    // MARK: - Mouse / pen

    private func pressure(of event: NSEvent) -> CGFloat {
        guard editor?.usePressure ?? true, event.subtype == .tabletPoint else { return 1 }
        return pressureCurve.widthFactor(forPressure: Double(event.pressure))
    }

    private func viewPoint(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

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
        if textView != nil {
            commitTextEditing()
            if activeTool == .text { return }   // bấm ra ngoài = kết thúc soạn chữ
        }
        window?.makeFirstResponder(self)
        editor.setCurrentPage(pageID)
        let vp = viewPoint(event)
        let tool = activeTool
        if tool == .hand {
            panLast = vp
            NSCursor.closedHand.set()
            return
        }
        if tool == .pen || tool == .highlighter || tool == .shape { NSEvent.isMouseCoalescingEnabled = false }
        interaction.viewScale = camera.zoom
        redraw(interaction.down(at: camera.viewToWorld(vp), pressure: pressure(of: event),
                                modifiers: event.modifierFlags, clickCount: event.clickCount, tool: tool))
        syncHoldTimer()
    }

    override func mouseDragged(with event: NSEvent) {
        let vp = viewPoint(event)
        if let last = panLast {
            pan(by: CGSize(width: vp.x - last.x, height: vp.y - last.y))
            panLast = vp
            return
        }
        interaction.shiftHeld = event.modifierFlags.contains(.shift)
        redraw(interaction.dragged(to: camera.viewToWorld(vp), pressure: pressure(of: event)))
        syncHoldTimer()
    }

    override func mouseUp(with event: NSEvent) {
        NSEvent.isMouseCoalescingEnabled = true
        if panLast != nil {
            panLast = nil
            window?.invalidateCursorRects(for: self)
            return
        }
        cancelHoldTimer()
        interaction.shiftHeld = event.modifierFlags.contains(.shift)
        redraw(interaction.up(at: camera.viewToWorld(viewPoint(event)), modifiers: event.modifierFlags))
        scheduleTileUpdate()   // cử chỉ xong: dựng snapshot mới, xin tile cho vùng vừa đổi
    }

    /// Trackpad: hai ngón = cuộn; chuột có bánh xe hoặc giữ ⌘ = phóng/thu quanh con trỏ.
    override func scrollWheel(with event: NSEvent) {
        let vp = viewPoint(event)
        if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
            let k: CGFloat = event.hasPreciseScrollingDeltas ? 0.01 : 0.1
            zoom(by: exp(event.scrollingDeltaY * k), at: vp)
        } else {
            pan(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
        }
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: viewPoint(event))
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
        interaction.viewScale = camera.zoom
        hoverCorner = activeTool == .lasso ? interaction.scaleCorner(at: camera.viewToWorld(viewPoint(event))) : nil
        // Chuột ở trên thanh công cụ/viên thu phóng nổi: con trỏ mũi tên, không vẽ vòng tẩy/hover dưới chrome.
        guard applyCanvasCursor(currentCursor(), atWindowPoint: event.locationInWindow) != .other else {
            redraw(interaction.hover(at: nil, tool: activeTool))
            return
        }
        redraw(interaction.hover(at: camera.viewToWorld(viewPoint(event)), tool: activeTool))
    }

    override func mouseExited(with event: NSEvent) {
        hoverCorner = nil
        if panLast == nil { NSCursor.arrow.set() }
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

    /// Không đăng ký cursor rect (xem CanvasCursor.swift). `invalidateCursorRects` (đổi công cụ, giữ Space,
    /// đầu tẩy của bút) vẫn gọi tới đây → cập nhật con trỏ ngay theo vị trí chuột hiện tại.
    override func resetCursorRects() {
        guard panLast == nil, let p = currentMouseWindowPoint,
              bounds.contains(convert(p, from: nil)) else { return }
        applyCanvasCursor(currentCursor(), atWindowPoint: p)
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
        guard let editor else { return }
        if textView != nil { commitTextEditing() }
        if let el = existing, case .text(let tc) = el.content {
            editingContent = tc
            editingID = el.id
            editingFrame = el.frame
        } else {
            editingContent = editor.textDefaults
            editingContent.string = ""
            editingID = UUID()
            let w: CGFloat = 180
            let h = TextMetrics.contentHeight(editingContent, width: w)
            editingFrame = CGRect(x: p.x, y: p.y - h / 2, width: w, height: h)
        }
        // Ô soạn ở toạ độ/cỡ thế giới trong lớp phủ phóng theo camera (pan/zoom sẽ chốt chữ).
        let host = TextEditingHostView(frame: bounds)
        host.showWorld(camera.viewToWorld(bounds))
        addSubview(host)
        textHost = host
        let tv = RichTextView(frame: .zero)
        RichTextEditing.configure(tv, content: editingContent, zoom: 1, paper: page?.paperColor.nsColor ?? .white, insertionColor: Theme.NS.accent)
        tv.resizeHandle = makeResizeHandle()
        RichTextEditing.layout(tv, textFrame: editingFrame, scale: 1, pointSize: 1 / camera.zoom)
        tv.delegate = self
        tv.styleHandler = { [weak self] change in self?.editor?.applyTextStyle(change) }
        applyTextBorderColor(tv)
        host.addSubview(tv)
        textView = tv
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        styleSync.flush()
        needsDisplay = true
    }

    /// Tay nắm góc của ô soạn: view riêng trên text view trong lớp phủ thế giới (không lấy focus của text view
    /// → không chốt chữ). Kéo = đổi cỡ trực tiếp; khung mới được chốt cùng nội dung (một bước hoàn tác).
    private func makeResizeHandle() -> TextResizeHandleView {
        let h = TextResizeHandleView()
        h.onResize = { [weak self] f, old in
            guard let self, let tv = self.textView else { return }
            self.editingFrame = f
            let slop = 8 / self.camera.zoom
            self.redraw(old.union(tv.frame).insetBy(dx: -slop, dy: -slop))
        }
        return h
    }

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
        RichTextEditing.layout(tv, textFrame: editingFrame, scale: 1, pointSize: 1 / camera.zoom)
        let slop = 8 / camera.zoom
        redraw(old.union(tv.frame).insetBy(dx: -slop, dy: -slop))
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
        persistCamera()   // editor gọi hàm này trước khi đóng/lưu đồng bộ
        guard let tv = textView, let id = editingID else { return }
        tv.unmarkText()   // chốt chữ IME đang soạn (Telex…) trước khi đọc storage
        textView = nil
        editingID = nil
        let content = RichTextEditing.content(of: tv, box: editingContent, zoom: 1)
        let frame = content.fittedFrame(editingFrame)
        tv.delegate = nil
        if let ts = tv.textStorage { tv.undoManager?.removeAllActions(withTarget: ts) }
        tv.undoManager?.removeAllActions(withTarget: tv)
        tv.removeFromSuperview()
        textHost?.removeFromSuperview()
        textHost = nil
        editor?.textStyle.isEditing = false
        editor?.commitText(on: pageID, id: id, content: content, frame: frame)
        editor?.refreshTextStyleState()
        let pad = TextMetrics.boxPadding, slop = 8 / camera.zoom
        redraw(frame.union(editingFrame).insetBy(dx: -(pad.width + slop), dy: -(pad.height + slop)))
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
        let p = camera.viewToWorld(convert(sender.draggingLocation, from: nil))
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
