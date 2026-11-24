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
    private var pageViews: [UUID: PageCanvasView] = [:]
    private var frames: [UUID: CGRect] = [:]
    private var order: [UUID] = []
    private var laidOutVersion = -1
    private var cancellable: AnyCancellable?
    private var didInitialFit = false
    private let margin: CGFloat = 40
    private let gap: CGFloat = 28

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
    }

    // MARK: Layout

    func sync() {
        guard editor.structureVersion != laidOutVersion || pageViews.isEmpty else { return }
        laidOutVersion = editor.structureVersion
        layoutPages(editor.notebook.pages)
    }

    private func layoutPages(_ pages: [Page]) {
        guard let container else { return }
        let maxW = pages.map(\.size.width).max() ?? 595
        let docW = maxW + margin * 2
        var y = margin
        var newFrames: [UUID: CGRect] = [:]
        var list: [CGRect] = []
        for page in pages {
            let f = CGRect(x: ((docW - page.size.width) / 2).rounded(), y: y,
                           width: page.size.width, height: page.size.height)
            let v: PageCanvasView
            if let existing = pageViews[page.id] {
                v = existing
            } else {
                v = PageCanvasView(pageID: page.id, editor: editor)
                container.addSubview(v)
                pageViews[page.id] = v
                editor.register(v)
            }
            v.frame = f
            v.needsDisplay = true
            newFrames[page.id] = f
            list.append(f)
            y += page.size.height + gap
        }
        for (id, v) in pageViews where newFrames[id] == nil {
            v.removeFromSuperview()
            pageViews[id] = nil
            editor.unregister(pageID: id)
        }
        frames = newFrames
        order = pages.map(\.id)
        container.pageFrames = list
        container.setFrameSize(NSSize(width: docW, height: y - gap + margin))
        container.needsDisplay = true

        if !didInitialFit {
            didInitialFit = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 80_000_000)
                self?.fitWidth()
                self?.scroll(toPage: 0)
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
            v.needsDisplay = true
            v.window?.invalidateCursorRects(for: v)
        }
    }

    @objc private func magnifyEnded(_ n: Notification) {
        magnificationChanged()
    }

    private func scroll(toPage i: Int) {
        guard let sv = scrollView, editor.notebook.pages.indices.contains(i),
              let f = frames[editor.notebook.pages[i].id] else { return }
        let clip = sv.contentView
        let target = NSRect(origin: CGPoint(x: clip.bounds.origin.x, y: f.minY - 16), size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(target).origin)
        sv.reflectScrolledClipView(clip)
    }

    /// Theo dõi trang hiện tại khi cuộn + giải phóng cache bitmap của trang ở xa.
    @objc private func boundsChanged(_ n: Notification) {
        guard let sv = scrollView else { return }
        let visible = sv.contentView.bounds
        let probeY = visible.minY + visible.height * 0.35
        var best = 0
        for (i, id) in order.enumerated() {
            if let f = frames[id], f.minY - gap <= probeY { best = i } else { break }
        }
        if best != editor.currentPageIndex {
            Task { @MainActor [weak self] in
                guard let self, self.editor.currentPageIndex != best else { return }
                self.editor.currentPageIndex = best
            }
        }
        let keep = visible.insetBy(dx: -visible.width, dy: -visible.height * 1.5)
        for (id, v) in pageViews where !(frames[id]?.intersects(keep) ?? false) {
            v.purgeCaches()
        }
    }
}
