import AppKit
import InkNoteCore
import SwiftUI

/// Thanh công cụ nổi của lớp vẽ trên màn hình, một hàng ngang: đầu thanh (công tắc Vẽ | Dùng máy, hoàn tác, tắt),
/// và ở chế độ Vẽ thêm đúng `ToolRail` (nằm ngang) + viên tuỳ chọn của editor.
/// Hàng cao cố định và neo trái: đổi công cụ chỉ làm đuôi bên phải (viên tuỳ chọn) dài/ngắn lại, phần trước không xê dịch.
struct ScreenOverlayToolbar: View {
    @ObservedObject var controller: ScreenOverlayController
    @ObservedObject var editor: NotebookEditor

    static let rowHeight: CGFloat = 44

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            header
            if controller.mode == .draw {
                ToolRail(editor: editor, axis: .horizontal)
                options
            }
        }
        .frame(height: Self.rowHeight)
        .fixedSize()
        // Panel đổi cỡ sau lượt layout này: trong lúc đó vẫn bám góc trên-trái thay vì căn giữa khung cũ.
        // Cần cả min 0: chỉ có max thì khung phình theo nội dung dài hơn panel và `NSHostingView` căn giữa nó.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        FloatingPanel(padding: EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 6)) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                SegmentedPills(selection: modeBinding, options: [(.draw, "Vẽ"), (.useComputer, "Dùng máy")])
                IconButton(symbol: "arrow.uturn.backward", help: "Hoàn tác (⌘Z)") { editor.undo() }
                IconButton(symbol: "arrow.uturn.forward", help: "Làm lại (⇧⌘Z)") { editor.redo() }
                IconButton(symbol: "power", help: "Tắt vẽ trên màn hình (⌃⌥D để bật lại)") { controller.request(.off) }
            }
        }
    }

    /// Dựng đúng như `ToolPalette`.
    @ViewBuilder private var options: some View {
        let set = ToolOptionSet(tool: editor.tool,
                                sections: ToolOptionsModel.sections(for: editor.tool, hasSelection: editor.selection != nil,
                                                                    selectionHasText: editor.selectionHasText))
        if !set.sections.isEmpty {
            ToolOptionsCapsule(editor: editor, set: set)
        }
    }

    private var modeBinding: Binding<ScreenOverlayMode> {
        Binding(get: { controller.mode == .useComputer ? .useComputer : .draw },
                set: { controller.request($0) })
    }
}

/// Báo khi kích thước mong muốn của nội dung SwiftUI đổi.
private final class ToolbarHostingView: NSHostingView<ScreenOverlayToolbar> {
    var onContentSizeChange: (() -> Void)?
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onContentSizeChange?()
    }
    override func layout() {
        super.layout()
        onContentSizeChange?()
    }
}

/// Panel chứa thanh công cụ: không kích hoạt app, nổi trên các panel vẽ, kéo được bằng nền, lớn nhỏ theo nội dung
/// nhưng giữ nguyên góc trên-trái.
final class ScreenOverlayToolbarPanel: NSPanel {
    static let autosaveName = "InkNoteScreenOverlayToolbar"
    private let host: ToolbarHostingView
    private var resizing = false

    init(controller: ScreenOverlayController, editor: NotebookEditor) {
        host = ToolbarHostingView(rootView: ScreenOverlayToolbar(controller: controller, editor: editor))
        host.sizingOptions = [.intrinsicContentSize, .preferredContentSize]
        let size = host.fittingSize
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isMovableByWindowBackground = true
        host.setFrameSize(size)
        contentView = host
        setContentSize(size)
        place()
        host.onContentSizeChange = { [weak self] in
            // Sau lượt layout hiện tại: `fittingSize` mới mới chính xác.
            DispatchQueue.main.async { self?.contentChanged() }
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Vị trí đã lưu nếu còn nằm trên một màn hình đang nối; không thì 24 pt từ góc trên-trái màn hình chính.
    /// Probe không bao giờ ghi UserDefaults thật.
    private func place() {
        var restored = false
        if ProcessInfo.processInfo.environment["INKNOTE_OVERLAY_PROBE"] == nil {
            restored = setFrameUsingName(Self.autosaveName)
                && NSScreen.screens.contains { $0.visibleFrame.intersects(frame) }
            setFrameAutosaveName(Self.autosaveName)
        }
        if !restored { placeInitially() }
    }

    /// Màn hình chứa thanh bị rút: không còn giao với màn hình nào thì về chỗ đặt ban đầu.
    func ensureOnScreen() {
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) { placeInitially() }
    }

    private func placeInitially() {
        guard let main = NSScreen.main ?? NSScreen.screens.first else { return }
        setFrameTopLeftPoint(NSPoint(x: main.visibleFrame.minX + 24, y: main.visibleFrame.maxY - 24))
    }

    private func contentChanged() {
        guard !resizing else { return }
        let size = host.fittingSize
        guard size.width > 0, size.height > 0, size != frame.size else { return }
        resizing = true
        defer { resizing = false }
        let topLeft = NSPoint(x: frame.minX, y: frame.maxY)
        setContentSize(size)
        setFrameTopLeftPoint(topLeft)
    }
}
