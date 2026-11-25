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
    @Environment(\.tabBarInset) private var tabBarInset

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

            SaveIndicator(editor: editor, status: editor.saveStatus)
                .padding(.trailing, 6)

            IconButton(symbol: "arrow.uturn.backward", help: "Hoàn tác (⌘Z)") { editor.undo() }
                .disabled(!editor.canUndo || busy)
            IconButton(symbol: "arrow.uturn.forward", help: "Làm lại (⇧⌘Z)") { editor.redo() }
                .disabled(!editor.canRedo || busy)
            PanelDivider()
            addMenu
            exportMenu
            ShortcutHelpButton(board: board)
        }
        // Toàn màn hình hoặc thanh tab đang hiện: ba nút đèn giao thông không nằm trong thanh này → bỏ chỗ chừa.
        .padding(.leading, isFullScreen || tabBarInset > 0 ? 12 : Theme.Chrome.trafficLightInset)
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
/// Sửa trên bản nháp cục bộ; chỉ ghi vào sổ sau ~0,4 s ngừng gõ (hoặc ngay khi Enter / mất focus / rời view)
/// để mỗi phím không làm đổi tiêu đề cửa sổ và dựng lại cả trình soạn.
private struct TitleField: View {
    @ObservedObject var editor: NotebookEditor
    @FocusState private var focused: Bool
    @State private var hovering = false
    @State private var draft = ""
    @State private var commitTask: Task<Void, Never>?

    var body: some View {
        TextField("Tên sổ", text: $draft)
            .textFieldStyle(.plain)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.textPrimary)
            .focused($focused)
            .onSubmit { commit(); focused = false }
            .padding(.horizontal, 8)
            .frame(minWidth: 120, idealWidth: 220, maxWidth: 280)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(focused ? Theme.surface : (hovering ? Theme.hover : .clear)))
            .hairlineBorder(RoundedRectangle(cornerRadius: 7, style: .continuous), focused ? Theme.accent.opacity(0.6) : .clear)
            .onHover { hovering = $0 }
            .help("Bấm để đổi tên")
            .onAppear { draft = editor.notebook.title }
            .onDisappear { commit() }
            .onChange(of: draft) { _, _ in scheduleCommit() }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            // Thay đổi từ bên ngoài (hoàn tác, đổi tên nơi khác): chỉ đồng bộ khi không đang gõ.
            .onChange(of: editor.notebook.title) { _, new in
                if !focused, draft != new { draft = new }
            }
    }

    private func scheduleCommit() {
        commitTask?.cancel()
        guard focused else { return }
        commitTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            commit()
        }
    }

    /// Ghi bản nháp vào sổ. Tên rỗng/toàn khoảng trắng: giữ tên cũ (và trả ô nhập về tên cũ khi không còn focus).
    private func commit() {
        commitTask?.cancel()
        commitTask = nil
        guard !editor.isClosed else { return }
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if !focused { draft = editor.notebook.title }
            return
        }
        guard draft != editor.notebook.title else { return }
        editor.notebook.title = draft
        editor.scheduleSave()
    }
}

/// Chỉ báo trạng thái lưu cạnh tên sổ. Chỉ view này quan sát `SaveStatus`.
/// "Đang lưu…" giữ hiện tối thiểu ~0,6 s để khỏi nháy khi ghi chỉ mất vài ms.
private struct SaveIndicator: View {
    let editor: NotebookEditor
    @ObservedObject var status: SaveStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: SaveState = .saved
    @State private var savingSince: Date?
    @State private var settleTask: Task<Void, Never>?

    private static let minSaving: TimeInterval = 0.6

    var body: some View {
        Group {
            if shown == .failed {
                Button { editor.saveNow() } label: { content }
                    .buttonStyle(.plain)
                    .help("Lưu lỗi. Bấm để thử lại")
            } else {
                content.help(helpText)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(shown == .failed ? .isButton : [])
        .onChange(of: status.state, initial: true) { _, new in follow(new) }
    }

    private var content: some View {
        HStack(spacing: 4) {
            icon.frame(width: 12, height: 12)
            Text(label).font(.system(size: 11)).lineLimit(1)
        }
        .foregroundStyle(shown == .failed ? Theme.danger : Theme.textSecondary)
        .frame(minWidth: 78, alignment: .trailing)   // sát nút hoàn tác, chữ đổi độ dài không xô nút
        .id(shown)
        .transition(.opacity)
    }

    @ViewBuilder private var icon: some View {
        switch shown {
        case .saved: Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
        case .unsaved: Image(systemName: "circle.fill").font(.system(size: 5))
        case .saving: ProgressView().controlSize(.mini).scaleEffect(0.7)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
        }
    }

    private var label: String {
        switch shown {
        case .saved: "Đã lưu"
        case .unsaved: "Chưa lưu"
        case .saving: "Đang lưu…"
        case .failed: "Lưu lỗi"
        }
    }

    private var helpText: String {
        switch shown {
        case .saved: "Mọi thay đổi đã được lưu"
        case .unsaved: "Có thay đổi chưa lưu, sẽ tự lưu sau giây lát"
        case .saving: "Đang ghi sổ vào đĩa"
        case .failed: "Lưu lỗi. Bấm để thử lại"
        }
    }

    private func show(_ s: SaveState) {
        guard shown != s else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { shown = s }
        savingSince = (s == .saving) ? Date() : nil
    }

    private func follow(_ new: SaveState) {
        settleTask?.cancel()
        settleTask = nil
        if shown == .saving, new != .saving, let since = savingSince {
            let remaining = Self.minSaving - Date().timeIntervalSince(since)
            if remaining > 0 {
                settleTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    show(status.state)
                }
                return
            }
        }
        show(new)
    }
}
