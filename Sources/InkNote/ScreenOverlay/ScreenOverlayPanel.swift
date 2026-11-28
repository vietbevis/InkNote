import AppKit
import InkNoteCore

/// Một panel trong suốt phủ đúng một màn hình, nội dung là `PageCanvasView` của trang thuộc màn hình đó.
/// Không kích hoạt app khi thành key; Dùng máy thì `ignoresMouseEvents` (bộ điều khiển đặt).
final class ScreenOverlayPanel: NSPanel {
    weak var editor: NotebookEditor?
    let canvas: PageCanvasView
    var pageID: UUID { canvas.pageID }

    init(frame: NSRect, pageID: UUID, editor: NotebookEditor) {
        self.editor = editor
        canvas = PageCanvasView(pageID: pageID, editor: editor)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false   // NSPanel mặc định ẩn khi app mất kích hoạt
        isReleasedWhenClosed = false
        animationBehavior = .none
        canvas.drawsOpaque = false
        canvas.frame = NSRect(origin: .zero, size: frame.size)
        canvas.autoresizingMask = [.width, .height]
        contentView = canvas
        initialFirstResponder = canvas
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Phủ cả thanh menu: không để AppKit đẩy khung xuống dưới thanh menu.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    // MARK: - Phím sửa

    /// Menu chính nhắm vào tab của cửa sổ InkNote, nên panel tự trả lời ⌘Z ⇧⌘Z ⌘X ⌘C ⌘V. Ô chữ đang soạn giữ
    /// hoàn tác và clipboard riêng của nó.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor, !(firstResponder is NSTextView), let key = event.charactersIgnoringModifiers?.lowercased()
        else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (mods, key) {
        case ([.command], "z"): editor.undo()
        case ([.command, .shift], "z"): editor.redo()
        case ([.command], "x"): editor.cutSelection()
        case ([.command], "c"): editor.copySelection()
        case ([.command], "v"): editor.pasteFromClipboard(onto: pageID, at: nil)
        default:
            // Phím tắt của canvas (⌘D...) rồi nuốt mọi ⌘-tổ hợp còn lại, trừ ⌘Q và ⌘,: không để lệnh menu của tab/cửa sổ
            // InkNote phía sau (⌘W, ⇧⌘N, ⌘T...) chạy khi đang vẽ trên màn hình.
            if mods.contains(.command) {
                if CanvasKeys.handle(event, editor: editor) { return true }
                if mods == [.command], key == "q" || key == "," { return super.performKeyEquivalent(with: event) }
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
        return true
    }

    /// Đường menu chính: `performUndo` gửi `undo:` / `redo:` tới nil khi cửa sổ key không phải `InkWindow`.
    /// Ô chữ đang soạn (nằm trước trong chuỗi responder nhưng không tự trả lời `undo:`) dùng hoàn tác chữ của nó.
    @objc func undo(_ sender: Any?) {
        if let tv = firstResponder as? NSTextView { tv.undoManager?.undo() } else { editor?.undo() }
    }
    @objc func redo(_ sender: Any?) {
        if let tv = firstResponder as? NSTextView { tv.undoManager?.redo() } else { editor?.redo() }
    }
    @objc func cut(_ sender: Any?) { editor?.cutSelection() }
    @objc func copy(_ sender: Any?) { editor?.copySelection() }
    @objc func paste(_ sender: Any?) { editor?.pasteFromClipboard(onto: pageID, at: nil) }
}
