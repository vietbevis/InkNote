import AppKit
import InkNoteCore
import SwiftUI

/// Thanh trên cùng 48 pt của trình soạn: về thư viện, ẩn/hiện danh sách trang, tên sổ (sửa tại chỗ),
/// hoàn tác/làm lại, menu thêm, menu xuất, trợ giúp phím tắt. Vùng trống kéo được cửa sổ.
struct EditorTopBar: View {
    @ObservedObject var editor: NotebookEditor
    @Binding var showSidebar: Bool
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isFullScreen = false

    private var board: Bool { editor.notebook.isWhiteboard }
    private var busy: Bool { editor.busyMessage != nil }

    var body: some View {
        HStack(spacing: 6) {
            BackButton(action: onClose)
                .disabled(busy)
            if !board {
                IconButton(symbol: "sidebar.left", selected: false, help: showSidebar ? "Ẩn danh sách trang" : "Hiện danh sách trang") {
                    withAnimation(Theme.animation(reduceMotion)) { showSidebar.toggle() }
                }
            }
            TitleField(editor: editor)
                .padding(.leading, 4)

            Spacer(minLength: 12)

            IconButton(symbol: "arrow.uturn.backward", help: "Hoàn tác (⌘Z)") { editor.undo() }
                .disabled(!editor.canUndo || busy)
            IconButton(symbol: "arrow.uturn.forward", help: "Làm lại (⇧⌘Z)") { editor.redo() }
                .disabled(!editor.canRedo || busy)
            PanelDivider()
            addMenu
            exportMenu
            ShortcutHelpButton(board: board)
        }
        .padding(.leading, isFullScreen ? 12 : Theme.Chrome.trafficLightInset)   // toàn màn hình: không còn nút đèn giao thông
        .onAppear { isFullScreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) ?? false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in isFullScreen = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in isFullScreen = false }
        .padding(.trailing, 12)
        .frame(height: Theme.Chrome.topBarHeight)
        .background { WindowDragArea() }
        .background(Theme.chrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private var addMenu: some View {
        IconMenu(symbol: "plus", help: board ? "Thêm ảnh, chữ, tài liệu" : "Thêm trang, ảnh, tài liệu") {
            if !board {
                Button("Trang mới (giống trang hiện tại)") { editor.addPage() }
                Menu("Trang mới với mẫu giấy") {
                    ForEach(PaperStyle.allCases) { s in
                        Button(s.title) { editor.addPage(style: s) }
                    }
                }
                Divider()
            }
            Button("Chèn ảnh…") { editor.insertImagesWithPanel() }
            Button("Dán từ clipboard") { editor.pasteFromClipboard(onto: nil) }
            Button("Nhập PDF / Word / tài liệu…") { editor.importDocumentsWithPanel() }
        }
        .disabled(busy)
    }

    private var exportMenu: some View {
        IconMenu(symbol: "square.and.arrow.up", help: "Xuất") {
            Button(board ? "Xuất bảng thành PDF…" : "Xuất cả sổ thành PDF…") { editor.exportPDFWithPanel() }
            Button(board ? "Xuất bảng thành PNG…" : "Xuất trang hiện tại thành PNG…") { editor.exportCurrentPagePNG() }
        }
        .disabled(busy)
    }
}

/// Nút "‹ Thư viện" dạng viên thuốc nhẹ.
private struct BackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                Text("Thư viện").font(.system(size: 13, weight: .medium))
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .frame(height: 28)
        }
        .buttonStyle(PillButtonStyle(kind: .subtle))
        .help("Về thư viện (⇧⌘L)")
    }
}

/// Tên sổ sửa tại chỗ: trông như chữ thường, hiện nền nhẹ khi hover/đang sửa.
private struct TitleField: View {
    @ObservedObject var editor: NotebookEditor
    @FocusState private var focused: Bool
    @State private var hovering = false

    var body: some View {
        TextField("Tên sổ", text: Binding(get: { editor.notebook.title },
                                          set: { editor.notebook.title = $0; editor.scheduleSave() }))
            .textFieldStyle(.plain)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.textPrimary)
            .focused($focused)
            .onSubmit { focused = false }
            .padding(.horizontal, 8)
            .frame(minWidth: 120, idealWidth: 220, maxWidth: 280)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(focused ? Theme.surface : (hovering ? Theme.hover : .clear)))
            .hairlineBorder(RoundedRectangle(cornerRadius: 7, style: .continuous), focused ? Theme.accent.opacity(0.6) : .clear)
            .onHover { hovering = $0 }
            .help("Bấm để đổi tên")
    }
}
