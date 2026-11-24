import AppKit
import InkNoteCore
import SwiftUI

struct EditorView: View {
    @ObservedObject var editor: NotebookEditor
    let onClose: () -> Void
    @State private var showSidebar = true

    var body: some View {
        VStack(spacing: 0) {
            EditorToolbar(editor: editor, showSidebar: $showSidebar, onClose: onClose)
            Divider()
            HStack(spacing: 0) {
                if editor.notebook.isWhiteboard {
                    WhiteboardCanvas(editor: editor)
                } else {
                    if showSidebar {
                        PageSidebar(editor: editor)
                            .frame(width: 168)
                        Divider()
                    }
                    NotebookCanvas(editor: editor)
                }
            }
            Divider()
            StatusBar(editor: editor)
        }
        .overlay {
            if let message = editor.busyMessage { BusyOverlay(message: message) }
        }
        .navigationTitle(editor.notebook.title)
        .alert("Có lỗi", isPresented: Binding(get: { editor.errorMessage != nil },
                                              set: { if !$0 { editor.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(editor.errorMessage ?? "")
        }
    }
}

// MARK: - Toolbar

struct EditorToolbar: View {
    @ObservedObject var editor: NotebookEditor
    @Binding var showSidebar: Bool
    let onClose: () -> Void

    private var titleBinding: Binding<String> {
        Binding(get: { editor.notebook.title },
                set: { editor.notebook.title = $0; editor.scheduleSave() })
    }

    private var board: Bool { editor.notebook.isWhiteboard }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Label("Thư viện", systemImage: "chevron.left")
            }
            .help("Về thư viện (⇧⌘L)")

            if !board {
                Button { showSidebar.toggle() } label: {
                    Image(systemName: "sidebar.left")
                }
                .help("Ẩn/hiện danh sách trang")
            }

            TextField("Tên sổ", text: titleBinding)
                .textFieldStyle(.plain)
                .font(.headline)
                .frame(width: 150)

            Divider().frame(height: 22)

            HStack(spacing: 2) {
                ForEach(Tool.allCases) { t in
                    ToolButton(tool: t, selected: editor.tool == t) { editor.tool = t }
                }
            }

            Divider().frame(height: 22)

            ToolOptions(editor: editor)

            Spacer(minLength: 8)

            Button { editor.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!editor.canUndo)
                .help("Hoàn tác (⌘Z)")
            Button { editor.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!editor.canRedo)
                .help("Làm lại (⇧⌘Z)")

            Menu {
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
            } label: {
                Image(systemName: "plus.rectangle.on.rectangle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help(board ? "Thêm ảnh, chữ, tài liệu" : "Thêm trang, ảnh, tài liệu")

            HStack(spacing: 4) {
                Button { editor.commands.send(.zoomOut) } label: { Image(systemName: "minus.magnifyingglass") }
                    .help("Thu nhỏ (⌘-)")
                Text("\(Int((editor.zoom * 100).rounded()))%")
                    .monospacedDigit()
                    .font(.callout)
                    .frame(width: 42)
                Button { editor.commands.send(.zoomIn) } label: { Image(systemName: "plus.magnifyingglass") }
                    .help("Phóng to (⌘=)")
                Button { editor.commands.send(.fitWidth) } label: { Image(systemName: "arrow.left.and.right.square") }
                    .help(board ? "Vừa nội dung (⌘0)" : "Vừa chiều rộng (⌘0)")
            }

            Menu {
                Button(board ? "Xuất bảng thành PDF…" : "Xuất cả sổ thành PDF…") { editor.exportPDFWithPanel() }
                Button(board ? "Xuất bảng thành PNG…" : "Xuất trang hiện tại thành PNG…") { editor.exportCurrentPagePNG() }
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Xuất")
        }
        .buttonStyle(.borderless)
        .padding(.leading, Theme.Chrome.trafficLightInset)
        .padding(.trailing, 12)
        .frame(height: Theme.Chrome.topBarHeight)
        .background(.bar)
    }
}

struct ToolButton: View {
    let tool: Tool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 30, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(selected ? Color.accentColor.opacity(0.2) : Color.clear)
                )
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tool.title) (\(tool.key.uppercased()))")
    }
}

struct ToolOptions: View {
    @ObservedObject var editor: NotebookEditor

    var body: some View {
        HStack(spacing: 8) {
            switch editor.tool {
            case .pen:
                ColorRow(colors: RGBA.penPalette, selected: editor.penColor) { pickPen($0) }
                customColor(get: { editor.penColor }, set: { pickPen($0) })
                WidthRow(widths: [1.2, 2, 3.2, 5], selected: editor.penWidth, color: editor.penColor) {
                    editor.penWidth = $0
                }
                Toggle("Lực nhấn", isOn: $editor.usePressure)
                    .toggleStyle(.checkbox)
                    .help("Dùng lực nhấn của bút trên bảng vẽ để thay đổi độ dày nét")
            case .highlighter:
                ColorRow(colors: RGBA.highlighterPalette, selected: editor.highlighterColor) {
                    editor.highlighterColor = $0
                }
                customColor(get: { editor.highlighterColor }, set: { editor.highlighterColor = $0 })
                WidthRow(widths: [8, 14, 22], selected: editor.highlighterWidth, color: editor.highlighterColor) {
                    editor.highlighterWidth = $0
                }
                Toggle("Tự kẻ thẳng", isOn: $editor.straightHighlighter)
                    .toggleStyle(.checkbox)
                    .help("Nét gần thẳng sẽ được nắn thẳng. Giữ ⇧ để luôn kẻ thẳng.")
            case .eraser:
                Picker("", selection: $editor.eraserMode) {
                    ForEach(EraserMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
                Slider(value: $editor.eraserSize, in: 6...60)
                    .frame(width: 110)
                Text("\(Int(editor.eraserSize)) pt")
                    .monospacedDigit()
                    .font(.caption)
            case .lasso:
                if editor.selection != nil {
                    ColorRow(colors: RGBA.penPalette, selected: nil) { editor.recolorSelection($0) }
                    Button("Nhân bản") { editor.duplicateSelection() }
                    Button(role: .destructive) { editor.deleteSelection() } label: {
                        Label("Xoá", systemImage: "trash")
                    }
                } else {
                    Text("Khoanh vùng để chọn nét, ảnh, chữ · kéo để di chuyển")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
            case .text:
                ColorRow(colors: RGBA.penPalette, selected: editor.penColor) { editor.penColor = $0 }
                Stepper(value: $editor.textSize, in: 8...72, step: 2) {
                    Text("\(Int(editor.textSize)) pt").monospacedDigit()
                }
            case .hand:
                Text("Kéo để cuộn · giữ Space khi đang dùng công cụ khác")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }
        }
        .lineLimit(1)
    }

    private func pickPen(_ c: RGBA) {
        editor.penColor = c
        if editor.selection != nil { editor.recolorSelection(c) }
    }

    private func customColor(get: @escaping () -> RGBA, set: @escaping (RGBA) -> Void) -> some View {
        ColorPicker("", selection: Binding(get: { Color(nsColor: get().nsColor) },
                                           set: { set(RGBA(nsColor: NSColor($0))) }),
                    supportsOpacity: false)
            .labelsHidden()
            .help("Màu tuỳ chọn")
    }
}

struct ColorRow: View {
    let colors: [RGBA]
    let selected: RGBA?
    let onPick: (RGBA) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(colors, id: \.self) { c in
                Circle()
                    .fill(Color(nsColor: c.nsColor))
                    .frame(width: 18, height: 18)
                    .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 0.5))
                    .overlay(
                        Circle()
                            .stroke(Color.accentColor, lineWidth: 2)
                            .padding(-3)
                            .opacity(selected == c ? 1 : 0)
                    )
                    .contentShape(Circle())
                    .onTapGesture { onPick(c) }
            }
        }
    }
}

struct WidthRow: View {
    let widths: [CGFloat]
    let selected: CGFloat
    let color: RGBA
    let onPick: (CGFloat) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(widths, id: \.self) { w in
                let d = min(18, w > 6 ? 4 + w * 0.6 : 3 + w * 2)
                Circle()
                    .fill(Color(nsColor: color.withAlpha(1).nsColor))
                    .frame(width: d, height: d)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(abs(selected - w) < 0.01 ? Color.accentColor.opacity(0.2) : Color.clear)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { onPick(w) }
            }
        }
    }
}

// MARK: - Sidebar

struct PageSidebar: View {
    @ObservedObject var editor: NotebookEditor

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(Array(editor.notebook.pages.enumerated()), id: \.element.id) { index, page in
                        PageThumb(editor: editor, page: page, index: index,
                                  selected: index == editor.currentPageIndex)
                            .id(page.id)
                            .onTapGesture { editor.goToPage(index) }
                            .contextMenu { menu(for: page, at: index) }
                    }
                    Button {
                        editor.addPage(after: editor.notebook.pages.count - 1)
                    } label: {
                        Label("Thêm trang", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    .padding(.top, 4)
                }
                .padding(.vertical, 14)
            }
            .onChange(of: editor.currentPageIndex) { _, newValue in
                guard editor.notebook.pages.indices.contains(newValue) else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(editor.notebook.pages[newValue].id, anchor: .center)
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private func menu(for page: Page, at index: Int) -> some View {
        Button("Thêm trang sau") { editor.addPage(after: index) }
        Button("Nhân bản") { editor.duplicatePage(at: index) }
        Button("Chuyển lên") { editor.movePage(from: index, by: -1) }
            .disabled(index == 0)
        Button("Chuyển xuống") { editor.movePage(from: index, by: 1) }
            .disabled(index == editor.notebook.pages.count - 1)
        if case .paper = page.background {
            Menu("Đổi mẫu giấy") {
                ForEach(PaperStyle.allCases) { s in
                    Button(s.title) { editor.setPaper(s, at: index) }
                }
            }
        }
        Divider()
        Button("Xoá trang", role: .destructive) { editor.deletePage(at: index) }
    }
}

struct PageThumb: View {
    @ObservedObject var editor: NotebookEditor
    let page: Page
    let index: Int
    let selected: Bool

    @State private var image: CGImage?

    var body: some View {
        VStack(spacing: 4) {
            thumbnail
                .aspectRatio(page.size, contentMode: .fit)
                .frame(width: 124)
                .overlay(
                    Rectangle()
                        .stroke(selected ? Color.accentColor : Color.black.opacity(0.15),
                                lineWidth: selected ? 2.5 : 0.5)
                )
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            Text("\(index + 1)")
                .font(.caption)
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
        }
        .contentShape(Rectangle())
        // Render nền, không bao giờ trong body; id đổi khi nội dung trang đổi (revision) → tải lại.
        .task(id: "\(page.id)-\(editor.revision(of: page.id))") {
            let rev = editor.revision(of: page.id)
            let img = await ThumbnailService.shared.thumbnail(for: page, revision: rev, assets: editor.assets, width: 124)
            if !Task.isCancelled, let img { image = img }
        }
    }

    @ViewBuilder private var thumbnail: some View {
        if let image {
            Image(decorative: image, scale: 2).resizable()
        } else {
            Rectangle().fill(Color.white)   // placeholder
        }
    }
}

// MARK: - Status bar

struct StatusBar: View {
    @ObservedObject var editor: NotebookEditor

    var body: some View {
        HStack(spacing: 14) {
            if editor.notebook.isWhiteboard {
                Text("Bảng trắng")
            } else {
                Text("Trang \(editor.currentPageIndex + 1)/\(editor.notebook.pages.count)")
            }
            Text("\(Int((editor.zoom * 100).rounded()))%")
            Spacer()
            Text(editor.notebook.isWhiteboard
                 ? "P bút · H dạ quang · E tẩy · L chọn · T chữ · G cuộn · Space để cuộn · ⌘+cuộn hoặc chụm để phóng · ⌘V dán"
                 : "P bút · H dạ quang · E tẩy · L chọn · T chữ · G cuộn · giữ Space để cuộn · ⌘V dán")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(.bar)
    }
}
