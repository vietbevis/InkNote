import AppKit
import InkNoteCore
import SwiftUI

/// Trình soạn: thanh trên cùng, danh sách trang (sổ tay), canvas tràn viền với bảng công cụ nổi,
/// viên thu phóng (phải dưới) và viên số trang (giữa dưới). Canvas là AppKit, không đổi.
struct EditorView: View {
    @ObservedObject var editor: NotebookEditor
    let onClose: () -> Void
    @State private var showSidebar = true
    @ObservedObject private var toolbarMetrics = ToolbarMetrics.shared
    /// Số hàng của thanh công cụ đã chốt (để có vùng trễ khi kéo cửa sổ quanh ngưỡng); nil khi chưa đo.
    @State private var toolbarRows: ToolbarRows?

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
        .background { WindowTitle(title: editor.notebook.title.isEmpty ? "Không tên" : editor.notebook.title) }
        .alert("Có lỗi", isPresented: Binding(get: { editor.errorMessage != nil },
                                              set: { if !$0 { editor.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(editor.errorMessage ?? "")
        }
    }

    /// Một hay hai hàng chỉ theo bề rộng canvas (không theo công cụ) → đổi công cụ không bao giờ xê dịch trang;
    /// dải trên canvas bị thanh che (content inset, cuộn tới trang, fit bảng trắng) theo đúng số hàng.
    private var canvas: some View {
        GeometryReader { geo in
            let rows = ToolbarLayout.rows(available: geo.size.width, tools: toolbarMetrics.tools,
                                          widestOptions: toolbarMetrics.widestOptions, current: toolbarRows)
            canvas(rows: rows)
                .onChange(of: rows, initial: true) { _, r in
                    if toolbarMetrics.isMeasured, toolbarRows != r { toolbarRows = r }
                }
        }
    }

    private func canvas(rows: ToolbarRows) -> some View {
        let inset = ToolbarLayout.topInset(rows)
        return Group {
            if board { WhiteboardCanvas(editor: editor, topInset: inset) } else { NotebookCanvas(editor: editor, topInset: inset) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            ToolPalette(editor: editor, rows: rows, metrics: toolbarMetrics).padding(.top, ToolbarLayout.topMargin)
        }
        .overlay(alignment: .bottomTrailing) {
            ZoomPill(editor: editor, viewport: editor.viewport, board: board).padding(16)
        }
        .overlay(alignment: .bottom) {
            if !board { PagePill(editor: editor, cursor: editor.pageCursor, count: editor.notebook.pages.count).padding(.bottom, 16) }
        }
    }
}
