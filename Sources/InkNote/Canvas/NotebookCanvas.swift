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
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for f in pageFrames where f.insetBy(dx: -16, dy: -16).intersects(dirtyRect) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 8,
                          color: NSColor.black.withAlphaComponent(0.28).cgColor)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(f)
            ctx.restoreGState()
        }
    }
}

struct NotebookCanvas: NSViewRepresentable {
    @ObservedObject var editor: NotebookEditor

    func makeCoordinator() -> CanvasCoordinator { CanvasCoordinator(editor: editor) }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.contentView = CenteringClipView()
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.autohidesScrollers = true
        sv.allowsMagnification = true
        sv.minMagnification = 0.25
        sv.maxMagnification = 4
        sv.borderType = .noBorder
        sv.drawsBackground = true
        sv.backgroundColor = .underPageBackgroundColor
        let doc = PagesContainerView(frame: NSRect(x: 0, y: 0, width: 800, height: 1000))
        sv.documentView = doc
        context.coordinator.attach(scrollView: sv, container: doc)
        return sv
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.sync()
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: CanvasCoordinator) {
        coordinator.detach()
    }
}

@MainActor
final class CanvasCoordinator: NSObject {
    let editor: NotebookEditor
    private weak var scrollView: NSScrollView?
    private weak var container: PagesContainerView?
    /// Chỉ các trang đang thấy (± một khung nhìn) + trang bận mới có view.
    private var pageViews: [UUID: PageCanvasView] = [:]
    private var pool: [PageCanvasView] = []
    private static let poolLimit = 6
    private var layout = PageLayout(sizes: [])
    private var order: [UUID] = []
    private var indexByID: [UUID: Int] = [:]
    private var laidOutVersion = -1
    private var cancellable: AnyCancellable?
    private var didInitialFit = false
    private var updateScheduled = false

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
        sync()
    }

    func detach() {
        NotificationCenter.default.removeObserver(self)
        cancellable = nil
        for (id, v) in pageViews { editor.unregister(pageID: id); v.removeFromSuperview() }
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
        container.setFrameSize(layout.documentSize)
        container.needsDisplay = true
        updateVisibleViews()

        if !didInitialFit {
            didInitialFit = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 80_000_000)
                self?.fitWidth()
                self?.scroll(toPage: 0)
            }
        }
    }

    /// Dựng/thu hồi view cho đúng các trang cần: giao với vùng nhìn mở rộng một khung nhìn mỗi phía, cộng trang bận.
    private func updateVisibleViews() {
        guard let sv = scrollView, let container, !order.isEmpty else { return }
        let visible = sv.contentView.bounds
        let expanded = visible.insetBy(dx: 0, dy: -visible.height)
        let range = layout.indices(intersecting: expanded)
        var busy = Set<Int>()
        for (id, v) in pageViews where v.isBusy { if let i = indexByID[id] { busy.insert(i) } }
        let keep = layout.viewsToKeep(visible: range, busy: busy)

        for (id, v) in pageViews {
            if let i = indexByID[id], keep.contains(i) { continue }
            recycle(v, id: id)
        }
        for i in keep.sorted() {
            let id = order[i]
            guard pageViews[id] == nil else { continue }
            let v: PageCanvasView
            if let reused = pool.popLast() {
                reused.prepareForReuse(pageID: id)
                v = reused
            } else {
                v = PageCanvasView(pageID: id, editor: editor)
            }
            v.frame = layout.frames[i]
            container.addSubview(v)
            pageViews[id] = v
            editor.register(v)
        }
    }

    private func recycle(_ v: PageCanvasView, id: UUID) {
        editor.unregister(pageID: id)
        pageViews[id] = nil
        v.removeFromSuperview()
        v.prepareForReuse(pageID: v.pageID)   // huỷ yêu cầu render và xoá trạng thái tạm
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
        let avail = sv.contentView.frame.width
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
    }

    private func scroll(toPage i: Int) {
        guard let sv = scrollView, layout.frames.indices.contains(i) else { return }
        let f = layout.frames[i]
        let clip = sv.contentView
        let target = NSRect(origin: CGPoint(x: clip.bounds.origin.x, y: f.minY - 16), size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(target).origin)
        sv.reflectScrolledClipView(clip)
        updateVisibleViews()
    }

    /// Theo dõi trang hiện tại khi cuộn (tìm nhị phân) + cập nhật tập view (gộp một lần mỗi vòng runloop).
    @objc private func boundsChanged(_ n: Notification) {
        guard let sv = scrollView, !order.isEmpty else { return }
        let visible = sv.contentView.bounds
        let best = layout.pageIndex(atY: visible.minY + visible.height * 0.35)
        if best != editor.currentPageIndex {
            Task { @MainActor [weak self] in
                guard let self, self.editor.currentPageIndex != best else { return }
                self.editor.currentPageIndex = best
            }
        }
        scheduleUpdate()
    }
}
