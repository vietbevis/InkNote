import AppKit
import InkNoteCore
import Combine
import SwiftUI

/// Clip view căn giữa trang khi trang hẹp hơn cửa sổ.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        if let doc = documentView {
            if rect.width > doc.frame.width { rect.origin.x = (doc.frame.width - rect.width) / 2 }
            if rect.height > doc.frame.height { rect.origin.y = (doc.frame.height - rect.height) / 2 }
        }
        return rect
    }
}

/// View chứa tất cả các trang, xếp dọc, vẽ bóng đổ dưới mỗi trang.
final class PagesContainerView: NSView {
    var pageFrames: [CGRect] = []
    /// Khoá PDF của từng trang (nil nếu nền không phải PDF) và các trang đang có view sống.
    var pdfKeys: [PDFPageKey?] = []
    var liveIndices: Set<Int> = []
    /// Hiện lại (tab nền được chọn lại): canvas theo kịp khung nhìn đã đổi lúc ẩn.
    var onUnhide: (() -> Void)?
    override var isFlipped: Bool { true }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        onUnhide?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        #if DEBUG || INKNOTE_PROBE
        let probeStart = RenderProbe.now()
        defer { ScrollBench.containerDrew(ms: RenderProbe.now() - probeStart) }
        #endif
        for f in pageFrames where f.insetBy(dx: -16, dy: -16).intersects(dirtyRect) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 12,
                          color: Theme.NS.pageShadow.cgColor)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(f)
            ctx.restoreGState()
        }
        drawPlaceholders(in: ctx, dirtyRect: dirtyRect)
    }

    /// Trang không có view (vượt giới hạn view sống khi thu nhỏ): vẽ bitmap xem trước đã cache, không render đồng bộ.
    private func drawPlaceholders(in ctx: CGContext, dirtyRect: NSRect) {
        for (i, f) in pageFrames.enumerated() where !liveIndices.contains(i) && f.intersects(dirtyRect) {
            guard pdfKeys.indices.contains(i), let key = pdfKeys[i],
                  let best = PDFRenderService.shared.bestAvailable(key) else { continue }
            ctx.saveGState()
            ctx.translateBy(x: f.minX, y: f.minY)
            PageRenderer.drawImageFlipped(best.image, in: CGRect(origin: .zero, size: f.size), ctx)
            ctx.restoreGState()
        }
        updatePlaceholderPreviews()
    }

    /// Xin ảnh xem trước cho các trang không view đang thấy mà chưa có bitmap: tối đa `maxPreviewsInFlight` yêu cầu,
    /// huỷ yêu cầu của trang đã cuộn khỏi khung nhìn (để đọc trước thật không phải xếp sau chúng).
    private func updatePlaceholderPreviews() {
        let service = PDFRenderService.shared
        let visible = visibleRect
        var needed: [PDFPageKey] = []
        for (i, f) in pageFrames.enumerated() where !liveIndices.contains(i) && f.intersects(visible) {
            guard pdfKeys.indices.contains(i), let key = pdfKeys[i], pdfSizes[key] != nil,
                  !failedPreviews.contains(key), service.bestAvailable(key) == nil else { continue }
            needed.append(key)
        }
        let plan = RenderScheduler.placeholderPreviews(inFlight: Set(previewRequests.keys), needed: needed,
                                                       limit: Self.maxPreviewsInFlight)
        for key in plan.cancel {
            if let r = previewRequests.removeValue(forKey: key) { service.cancel(r.token) }
        }
        guard let assets else { return }
        for key in plan.start {
            guard let size = pdfSizes[key] else { continue }
            previewSerial += 1
            let serial = previewSerial
            let token = service.request(key, pageSize: size, assets: assets, density: PDFRenderService.previewBucket,
                                        priority: .prefetch) { [weak self] img, _ in
                guard let self, self.previewRequests[key]?.serial == serial else { return }
                self.previewRequests[key] = nil
                if img == nil { self.failedPreviews.insert(key) }
                self.needsDisplay = true
            }
            previewRequests[key] = (token, serial)
        }
    }

    /// Huỷ mọi yêu cầu xem trước (khi gỡ canvas).
    func cancelPlaceholderPreviews() {
        for r in previewRequests.values { PDFRenderService.shared.cancel(r.token) }
        previewRequests.removeAll()
    }

    private static let maxPreviewsInFlight = 4
    private var previewRequests: [PDFPageKey: (token: RenderToken, serial: Int)] = [:]
    private var previewSerial = 0
    private var failedPreviews: Set<PDFPageKey> = []
    var pdfSizes: [PDFPageKey: CGSize] = [:]
    var assets: AssetStore?
}

struct NotebookCanvas: NSViewRepresentable {
    @ObservedObject var editor: NotebookEditor
    /// Dải trên cùng bị viên tuỳ chọn nổi che (cố định một hàng).
    var topInset: CGFloat

    func makeCoordinator() -> CanvasCoordinator { CanvasCoordinator(editor: editor) }

    func makeNSView(context: Context) -> NSScrollView {
        #if DEBUG
        ViewBuildProbe.canvases += 1
        #endif
        let sv = NSScrollView()
        sv.contentView = CenteringClipView()
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.autohidesScrollers = true
        sv.allowsMagnification = true
        sv.minMagnification = 0.25
        sv.maxMagnification = 4
        sv.borderType = .noBorder
        sv.automaticallyAdjustsContentInsets = false
        sv.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
        context.coordinator.topInset = topInset
        sv.drawsBackground = true
        sv.backgroundColor = Theme.NS.canvasBackground
        let doc = PagesContainerView(frame: NSRect(x: 0, y: 0, width: 800, height: 1000))
        sv.documentView = doc
        context.coordinator.attach(scrollView: sv, container: doc)
        return sv
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        // Chỉ đổi khi số hàng của thanh đổi (đổi cỡ cửa sổ), không bao giờ khi đổi công cụ.
        if nsView.contentInsets.top != topInset {
            nsView.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
            context.coordinator.topInset = topInset
        }
        context.coordinator.sync()
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: CanvasCoordinator) {
        coordinator.detach()
    }
}

@MainActor
final class CanvasCoordinator: NSObject {
    let editor: NotebookEditor
    /// = contentInsets.top của scroll view (dải bị thanh công cụ che).
    var topInset = ToolbarLayout.topInset
    private weak var scrollView: NSScrollView?
    private weak var container: PagesContainerView?
    /// Chỉ các trang đang thấy (± một khung nhìn) + trang bận mới có view.
    private var pageViews: [UUID: PageCanvasView] = [:]
    private var pool: [PageCanvasView] = []
    private static let poolLimit = 6
    /// Số view trang sống tối đa (khi thu nhỏ nhiều); trang thừa vẽ từ ảnh xem trước của container.
    private static let maxLiveViews = 16
    private var layout = PageLayout(sizes: [])
    private var order: [UUID] = []
    private var indexByID: [UUID: Int] = [:]
    private var laidOutVersion = -1
    private var cancellable: AnyCancellable?
    private var didInitialFit = false
    /// Đã đặt khung nhìn ban đầu (fit hoặc khôi phục) — chỉ khi đó vị trí nhìn mới đáng lưu.
    private var initialViewApplied = false
    private var updateScheduled = false
    /// Render sẵn nền PDF của các trang trong cửa sổ ±1 khung nhìn (chưa thấy), tối đa vài yêu cầu cùng lúc.
    private var prefetches: [PDFPageKey: (token: RenderToken, bucket: CGFloat, serial: Int, pageID: UUID)] = [:]
    private var prefetchSerial = 0
    /// Trang render thất bại khi đọc trước: không thử lại liên tục (view tự thử lại có lùi khi trang hiện ra).
    private var prefetchFailed: Set<PDFPageKey> = []
    private static let maxPrefetchInFlight = 3
    private var lastScrollY: CGFloat?
    private var scrollDirection = 0
    private var isScrolling = false
    private lazy var scrollIdle = Debouncer(delay: 0.15) { [weak self] in self?.scrollEnded() }

    init(editor: NotebookEditor) {
        self.editor = editor
    }

    func attach(scrollView sv: NSScrollView, container: PagesContainerView) {
        scrollView = sv
        self.container = container
        sv.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged(_:)),
                                               name: NSView.boundsDidChangeNotification, object: sv.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(magnifyEnded(_:)),
                                               name: NSScrollView.didEndLiveMagnifyNotification, object: sv)
        cancellable = editor.commands.sink { [weak self] cmd in self?.handle(cmd) }
        container.onUnhide = { [weak self] in self?.didUnhide() }
        sync()
    }

    func detach() {
        recordViewPosition()
        if !editor.isClosed { editor.endAllTextEditing() }   // chốt chữ đang nhập trước khi thu hồi view
        NotificationCenter.default.removeObserver(self)
        cancellable = nil
        container?.onUnhide = nil
        for p in prefetches.values { PDFRenderService.shared.cancel(p.token) }
        prefetches.removeAll()
        container?.cancelPlaceholderPreviews()
        for (id, v) in pageViews { editor.unregister(pageID: id); v.recycleForPool(); v.removeFromSuperview() }
        pageViews.removeAll()
        pool.removeAll()
    }

    // MARK: Layout

    func sync() {
        guard editor.structureVersion != laidOutVersion || order.isEmpty else { return }
        laidOutVersion = editor.structureVersion
        layoutPages(editor.notebook.pages)
    }

    private func layoutPages(_ pages: [Page]) {
        guard let container else { return }
        layout = PageLayout(sizes: pages.map(\.size))
        order = pages.map(\.id)
        indexByID = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        // View của trang đã bị xoá → thu hồi (kể cả đang bận: trang không còn nữa).
        for (id, v) in pageViews where indexByID[id] == nil { recycle(v, id: id) }
        for (id, v) in pageViews { if let i = indexByID[id] { v.frame = layout.frames[i]; v.needsDisplay = true } }
        container.pageFrames = layout.frames
        container.assets = editor.assets
        prefetchFailed.removeAll()
        container.pdfKeys = pages.map { p in
            if case .pdf(let a, let i) = p.background { return PDFPageKey(folder: editor.assets.folder, asset: a, index: i) }
            return nil
        }
        container.pdfSizes = [:]
        for (i, k) in container.pdfKeys.enumerated() { if let k { container.pdfSizes[k] = pages[i].size } }
        container.setFrameSize(layout.documentSize)
        container.needsDisplay = true
        updateVisibleViews()

        if !didInitialFit {
            didInitialFit = true
            // Có vị trí đã lưu: khôi phục ngay khi khung nhìn có bề rộng thật (tránh hiện trang 1 rồi mới nhảy); Task 80 ms là dự phòng.
            if editor.viewPosition != nil, let clip = scrollView?.contentView {
                NotificationCenter.default.addObserver(self, selector: #selector(clipFrameChanged(_:)),
                                                       name: NSView.frameDidChangeNotification, object: clip)
                if clip.frame.width > 50 { applyInitialView() }
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 80_000_000)
                self?.applyInitialView()
            }
        }
    }

    @objc private func clipFrameChanged(_ n: Notification) {
        if let clip = n.object as? NSView, clip.frame.width > 50 { applyInitialView() }
    }

    /// Khôi phục vị trí đã lưu, hoặc vừa chiều rộng + trang đầu. Chạy đúng một lần.
    private func applyInitialView() {
        guard !initialViewApplied, let sv = scrollView else { return }
        initialViewApplied = true
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: sv.contentView)
        if let pos = editor.viewPosition {
            sv.magnification = min(max(pos.magnification, sv.minMagnification), sv.maxMagnification)
            magnificationChanged()
            let clip = sv.contentView
            let target = NSRect(origin: pos.visibleOrigin(in: layout), size: clip.bounds.size)
            clip.scroll(to: clip.constrainBoundsRect(target).origin)
            sv.reflectScrolledClipView(clip)
            updateVisibleViews()
        } else {
            fitWidth()
            scroll(toPage: 0)
        }
    }

    /// Dựng/thu hồi view cho đúng các trang cần: giao với vùng nhìn mở rộng một khung nhìn mỗi phía, cộng trang bận.
    /// Ẩn (tab nền, kể cả khi cửa sổ đổi cỡ): không dựng view trang, không đọc trước; hiện lại thì `didUnhide` chạy lại.
    private func updateVisibleViews() {
        guard let sv = scrollView, let container, !order.isEmpty, !sv.isHiddenOrHasHiddenAncestor else { return }
        let visible = sv.contentView.bounds
        let expanded = visible.insetBy(dx: 0, dy: -visible.height)
        let range = layout.indices(intersecting: expanded)
        var busy = Set<Int>()
        for (id, v) in pageViews where v.isBusy { if let i = indexByID[id] { busy.insert(i) } }
        let focus = layout.pageIndex(atY: visible.midY)
        let current = Set(pageViews.keys.compactMap { indexByID[$0] })
        let plan = ViewRecyclingPolicy.plan(visible: range, busy: busy, current: current,
                                            focus: focus, maxLive: Self.maxLiveViews)

        for (id, v) in pageViews {
            if let i = indexByID[id], plan.keep.contains(i) { continue }
            recycle(v, id: id)
        }
        for i in plan.create {
            let id = order[i]
            guard pageViews[id] == nil else { continue }
            let v: PageCanvasView
            if let reused = pool.popLast() {
                reused.prepareForReuse(pageID: id)
                v = reused
            } else {
                v = PageCanvasView(pageID: id, editor: editor)
            }
            #if DEBUG
            if sv.isHiddenOrHasHiddenAncestor { ViewBuildProbe.hiddenPageViews += 1 }
            #endif
            v.frame = layout.frames[i]
            v.isScrolling = isScrolling
            container.addSubview(v)
            pageViews[id] = v
            editor.register(v)
        }
        let live = Set(pageViews.keys.compactMap { indexByID[$0] })
        if live != container.liveIndices {
            // Trang vừa có view được view (đục) che; chỉ trang vừa mất view mới cần container vẽ ảnh xem trước.
            let gone = container.liveIndices.subtracting(live)
            container.liveIndices = live
            for i in gone where layout.frames.indices.contains(i) { container.setNeedsDisplay(layout.frames[i]) }
        }
        if let y = lastScrollY, y != visible.minY { scrollDirection = visible.minY > y ? 1 : -1 }
        lastScrollY = visible.minY
        // Đang cuộn: đọc trước thêm một khung nhìn nữa về phía đang tới (trang PDF nặng render mất vài trăm ms).
        var ahead = expanded
        if isScrolling && scrollDirection != 0 {
            ahead = scrollDirection > 0 ? CGRect(x: expanded.minX, y: expanded.minY, width: expanded.width, height: expanded.height + visible.height)
                                        : CGRect(x: expanded.minX, y: expanded.minY - visible.height, width: expanded.width, height: expanded.height + visible.height)
        }
        updatePrefetch(visible: layout.indices(intersecting: visible), window: layout.indices(intersecting: ahead))
    }

    /// Đọc trước: render nền PDF (đúng bucket của độ phóng × backing scale) cho các trang trong cửa sổ
    /// (±1 khung nhìn, +1 nữa về phía đang cuộn) mà chưa thấy, phía đang cuộn tới trước. Huỷ trang ra khỏi cửa sổ; tối đa `maxPrefetchInFlight` yêu cầu cùng lúc.
    private func updatePrefetch(visible: Range<Int>, window: Range<Int>) {
        guard let sv = scrollView else { return }
        let service = PDFRenderService.shared
        let pages = editor.notebook.pages
        let needed = max(sv.magnification, 0.01) * (sv.window?.backingScaleFactor ?? 2)
        var wanted: [PDFPageKey: (size: CGSize, bucket: CGFloat, pageID: UUID)] = [:]
        var order: [PDFPageKey] = []
        for i in window where pages.indices.contains(i) {
            guard case .pdf(let asset, let index) = pages[i].background else { continue }
            let key = PDFPageKey(folder: editor.assets.folder, asset: asset, index: index)
            let target = PDFRenderService.targetBucket(needed: needed, pageSize: pages[i].size, scrolling: isScrolling)
            wanted[key] = (pages[i].size, target, pages[i].id)
        }
        // Giữ yêu cầu của trang còn trong cửa sổ (kể cả vừa hiện ra: view sẽ gộp vào và nâng lên `.visible`).
        for (key, p) in prefetches where wanted[key]?.bucket != p.bucket {
            service.cancel(p.token)
            prefetches[key] = nil
        }
        guard prefetches.count < Self.maxPrefetchInFlight else { return }
        for i in RenderScheduler.pagesToPrefetch(visible: visible, window: window, direction: scrollDirection, limit: window.count) {
            guard pages.indices.contains(i), case .pdf(let asset, let index) = pages[i].background else { continue }
            let key = PDFPageKey(folder: editor.assets.folder, asset: asset, index: index)
            order.append(key)
        }
        for key in order {
            guard prefetches.count < Self.maxPrefetchInFlight else { break }
            guard prefetches[key] == nil, !prefetchFailed.contains(key), let w = wanted[key] else { continue }
            let best = service.bestAvailable(key, density: w.bucket)?.scale
            guard PDFRenderService.needsRender(displayed: best, needed: needed, target: w.bucket) else { continue }
            #if DEBUG
            if sv.isHiddenOrHasHiddenAncestor { ViewBuildProbe.hiddenPDFRenders += 1 }
            #endif
            prefetchSerial += 1
            let serial = prefetchSerial
            let token = service.request(key, pageSize: w.size, assets: editor.assets, density: w.bucket,
                                        maxPixels: PDFRenderService.pixelCap(scrolling: isScrolling),
                                        priority: .prefetch) { [weak self] img, _ in
                guard let self, self.prefetches[key]?.serial == serial else { return }
                let pageID = self.prefetches[key]?.pageID
                self.prefetches[key] = nil
                if img == nil { self.prefetchFailed.insert(key) }
                else if let id = pageID { self.pageViews[id]?.refreshBackground() }
                self.scheduleUpdate()   // xin trang kế tiếp
            }
            prefetches[key] = (token, w.bucket, serial, w.pageID)
        }
    }

    /// Có cuộn: các trang dùng bucket giới hạn điểm ảnh; yên 150 ms thì nâng các trang đang có view lên bucket thật.
    private func noteScrolling() {
        if !isScrolling {
            isScrolling = true
            for v in pageViews.values { v.isScrolling = true }
        }
        scrollIdle.trigger()
    }

    private func scrollEnded() {
        // Ẩn: chưa nâng bucket (xin render); hiện lại thì `didUnhide` hẹn lại.
        guard isScrolling, scrollView?.isHiddenOrHasHiddenAncestor == false else { return }
        isScrolling = false
        for v in pageViews.values { v.scrollingEnded() }
        scheduleUpdate()
    }

    private func recycle(_ v: PageCanvasView, id: UUID) {
        editor.unregister(pageID: id)
        pageViews[id] = nil
        v.removeFromSuperview()
        v.recycleForPool()   // huỷ token render của view và xoá trạng thái tạm
        if pool.count < Self.poolLimit { pool.append(v) }
    }

    /// Gộp nhiều thông báo cuộn thành một lần cập nhật mỗi vòng runloop.
    private func scheduleUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateScheduled = false
                self.updateVisibleViews()
            }
        }
    }

    // MARK: Commands

    private func handle(_ cmd: CanvasCommand) {
        sync()
        guard let sv = scrollView else { return }
        switch cmd {
        case .scrollToPage(let i): scroll(toPage: i)
        case .zoomIn: setMagnification(sv.magnification * 1.25)
        case .zoomOut: setMagnification(sv.magnification / 1.25)
        case .fitWidth: fitWidth()
        case .actualSize: setMagnification(1)
        }
    }

    private func setMagnification(_ m: CGFloat) {
        guard let sv = scrollView else { return }
        let clip = sv.contentView
        let center = CGPoint(x: clip.bounds.midX, y: clip.bounds.midY)
        sv.setMagnification(min(max(m, sv.minMagnification), sv.maxMagnification), centeredAt: center)
        magnificationChanged()
    }

    private func fitWidth() {
        guard let sv = scrollView, let container else { return }
        // Chừa `railClearance` ở cả hai bên: trang vẫn căn giữa và không nằm dưới thanh công cụ dọc bên trái.
        let avail = sv.contentView.frame.width - 2 * ToolbarLayout.railClearance
        guard avail > 50, container.frame.width > 0 else { return }
        sv.magnification = min(max(avail / container.frame.width, sv.minMagnification), 2.5)
        magnificationChanged()
        scroll(toPage: editor.currentPageIndex)
    }

    private func magnificationChanged() {
        editor.zoom = scrollView?.magnification ?? 1
        for v in pageViews.values {
            v.noteMagnificationChange()
            v.window?.invalidateCursorRects(for: v)
        }
        scheduleUpdate()
    }

    @objc private func magnifyEnded(_ n: Notification) {
        magnificationChanged()
        recordViewPosition()
    }

    private func scroll(toPage i: Int) {
        guard let sv = scrollView, layout.frames.indices.contains(i) else { return }
        let f = layout.frames[i]
        let clip = sv.contentView
        // Đỉnh trang cách mép trên khung nhìn ~72 pt màn hình (dưới bảng công cụ nổi), tính theo toạ độ tài liệu.
        let lead = (topInset + 8) / max(sv.magnification, 0.01)
        let target = NSRect(origin: CGPoint(x: clip.bounds.origin.x, y: f.minY - lead), size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(target).origin)
        sv.reflectScrolledClipView(clip)
        updateVisibleViews()
    }

    /// Theo dõi trang hiện tại khi cuộn (tìm nhị phân) + cập nhật tập view (gộp một lần mỗi vòng runloop). Ẩn (cửa sổ
    /// đổi cỡ khi tab ở nền): bỏ qua, `didUnhide` làm bù.
    @objc private func boundsChanged(_ n: Notification) {
        guard let sv = scrollView, !order.isEmpty, !sv.isHiddenOrHasHiddenAncestor else { return }
        trackCurrentPage()
        noteScrolling()
        scheduleUpdate()
        recordViewPosition()
    }

    /// Ghi vị trí nhìn hiện tại vào editor (editor tự gộp lần ghi `view.json`). Chỉ sau khi đã khôi phục/fit lần đầu,
    /// để lần cuộn tạm lúc dựng không đè vị trí đã lưu.
    private func recordViewPosition() {
        guard initialViewApplied, !layout.frames.isEmpty, let sv = scrollView, !editor.isClosed else { return }
        editor.setViewPosition(NotebookViewPosition(layout: layout, visibleOrigin: sv.contentView.bounds.origin,
                                                    magnification: sv.magnification))
    }

    /// Hiện lại sau khi ẩn: trang hiện tại và tập view theo khung nhìn hiện tại; lần cuộn dở lúc ẩn thì kết thúc
    /// sau 150 ms.
    private func didUnhide() {
        guard scrollView != nil, !order.isEmpty else { return }
        trackCurrentPage()
        if isScrolling { scrollIdle.trigger() }
        scheduleUpdate()
    }

    private func trackCurrentPage() {
        guard let sv = scrollView else { return }
        let visible = sv.contentView.bounds
        let best = layout.pageIndex(atY: visible.minY + visible.height * 0.35)
        if best != editor.currentPageIndex {
            Task { @MainActor [weak self] in
                guard let self, self.editor.currentPageIndex != best else { return }
                self.editor.currentPageIndex = best
            }
        }
    }
}
