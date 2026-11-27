import AppKit
import InkNoteCore
import SwiftUI

/// Trình soạn: thanh trên cùng, danh sách trang (sổ tay), canvas tràn viền với bảng công cụ nổi,
/// viên thu phóng (phải dưới) và viên số trang (giữa dưới). Canvas là AppKit, không đổi.
struct EditorView: View {
    @ObservedObject var editor: NotebookEditor
    let onClose: () -> Void
    @State private var showSidebar = true
    @Environment(\.tabIsSelected) private var isSelected

    private var board: Bool { editor.notebook.isWhiteboard }

    var body: some View {
        VStack(spacing: 0) {
            EditorTopBar(editor: editor, showSidebar: $showSidebar, onClose: onClose)
            HStack(spacing: 0) {
                if !board && showSidebar {
                    PageSidebar(editor: editor, cursor: editor.pageCursor)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                canvas
            }
        }
        .overlay {
            if let message = editor.busyMessage { BusyOverlay(message: message) }
        }
        .alert("Có lỗi", isPresented: Binding(get: { editor.errorMessage != nil },
                                              set: { if !$0 { editor.errorMessage = nil } }).whenSelected(isSelected)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(editor.errorMessage ?? "")
        }
    }

    /// Dải trên canvas bị viên tuỳ chọn che (content inset, cuộn tới trang, fit bảng trắng) cố định một hàng;
    /// thanh công cụ dọc nằm bên trái cách mép `railMargin`, căn giữa theo chiều cao.
    private var canvas: some View {
        let inset = ToolbarLayout.topInset
        return Group {
            if board { WhiteboardCanvas(editor: editor, topInset: inset) } else { NotebookCanvas(editor: editor, topInset: inset) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            ToolPalette(editor: editor).padding(.top, ToolbarLayout.topMargin)
        }
        .overlay(alignment: .leading) {
            ToolRail(editor: editor).padding(.leading, ToolbarLayout.railMargin)
        }
        .overlay(alignment: .bottomTrailing) {
            ZoomPill(editor: editor, viewport: editor.viewport, board: board).padding(16)
        }
        .overlay(alignment: .bottom) {
            if !board { PagePill(editor: editor, cursor: editor.pageCursor, count: editor.notebook.pages.count).padding(.bottom, 16) }
        }
    }
}
