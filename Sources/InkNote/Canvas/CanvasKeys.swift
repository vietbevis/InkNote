import AppKit
import InkNoteCore

/// Phím tắt dùng chung cho trang sổ tay và bảng trắng (không gồm Space — mỗi view tự xử lý cuộn).
@MainActor
enum CanvasKeys {
    /// Trả về true nếu phím đã được xử lý.
    static func handle(_ event: NSEvent, editor: NotebookEditor) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        if mods.isEmpty {
            switch event.keyCode {
            case 51, 117:   // delete, forward delete
                editor.deleteSelection()
                return true
            case 53:        // esc
                editor.clearSelection()
                return true
            default:
                break
            }
            if let ch = event.charactersIgnoringModifiers?.lowercased() {
                if let t = Tool.allCases.first(where: { $0.key == ch }) {
                    editor.tool = t
                    return true
                }
                // B/C/M/N: chọn bút với kiểu đó, qua cùng đường với nút trên thanh dọc (nạp lại màu/độ dày của ô).
                if let s = PenStyle.allCases.first(where: { $0.key == ch }) {
                    editor.select(.pen(s))
                    return true
                }
            }
        }
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "d" {
            editor.duplicateSelection()
            return true
        }
        return false
    }
}
