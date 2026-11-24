import AppKit
import InkNoteCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState

    var body: some View {
        Group {
            if let editor = state.editor {
                EditorView(editor: editor) { state.closeEditor(library: library) }
                    .id(editor.id)
            } else {
                LibraryView()
            }
        }
        .sheet(isPresented: $state.showNewNotebookSheet) {
            NewNotebookSheet { title, style, size, color in
                do {
                    let id = try library.createNotebook(title: title, style: style, size: size, paperColor: color)
                    state.open(id, library: library)
                } catch {
                    state.errorMessage = "Không tạo được sổ tay: \(error.localizedDescription)"
                }
            }
        }
        .alert("Có lỗi", isPresented: Binding(get: { state.errorMessage != nil },
                                              set: { if !$0 { state.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(state.errorMessage ?? "")
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState
    @State private var search = ""
    @State private var renaming: NotebookMeta?
    @State private var renameText = ""
    @State private var pendingDelete: NotebookMeta?
    @State private var busyMessage: String?

    private var filtered: [NotebookMeta] {
        search.isEmpty ? library.notebooks
            : library.notebooks.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if library.notebooks.isEmpty {
                emptyState
            } else {
                grid
            }
        }
        .overlay {
            if let busyMessage { BusyOverlay(message: busyMessage) }
        }
        .navigationTitle("InkNote")
        .alert("Đổi tên sổ tay", isPresented: Binding(get: { renaming != nil },
                                                     set: { if !$0 { renaming = nil } })) {
            TextField("Tên", text: $renameText)
            Button("Lưu") {
                if let r = renaming { library.rename(r.id, to: renameText) }
                renaming = nil
            }
            Button("Huỷ", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Xoá sổ tay này?",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { nb in
            Button("Chuyển vào Thùng rác", role: .destructive) { library.delete(nb.id) }
        } message: { nb in
            Text("“\(nb.title)” sẽ được chuyển vào Thùng rác của macOS, bạn vẫn khôi phục được.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Thư viện").font(.largeTitle.bold())
            Spacer()
            TextField("Tìm theo tên…", text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
            Button {
                importAsNotebook()
            } label: {
                Label("Nhập PDF / Word…", systemImage: "square.and.arrow.down")
            }
            Button {
                state.newWhiteboard(library: library)
            } label: {
                Label("Bảng trắng mới", systemImage: "scribble.variable")
            }
            Button {
                state.showNewNotebookSheet = true
            } label: {
                Label("Sổ tay mới", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "book.pages")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("Chưa có sổ tay nào").font(.title2.bold())
            Text("Tạo sổ tay mới để ghi chép, hoặc nhập một file PDF / Word để viết chú thích lên đó.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack {
                Button("Nhập PDF / Word…") { importAsNotebook() }
                Button("Bảng trắng mới") { state.newWhiteboard(library: library) }
                Button("Tạo sổ tay mới") { state.showNewNotebookSheet = true }
                    .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 220), spacing: 28)], spacing: 28) {
                ForEach(filtered) { nb in
                    NotebookCard(meta: nb,
                                 thumbnailURL: library.thumbnailURL(for: nb.id),
                                 version: library.thumbnailVersion)
                        .onTapGesture { state.open(nb.id, library: library) }
                        .contextMenu {
                            Button("Mở") { state.open(nb.id, library: library) }
                            Button("Đổi tên…") {
                                renameText = nb.title
                                renaming = nb
                            }
                            Button("Nhân bản") { library.duplicate(nb.id) }
                            Divider()
                            Button("Xoá…", role: .destructive) { pendingDelete = nb }
                        }
                }
            }
            .padding(28)
        }
    }

    private func importAsNotebook() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = DocumentImporter.allowedTypes
        panel.allowsMultipleSelection = false
        panel.message = "Chọn file PDF, Word (.docx/.doc), RTF, TXT/MD hoặc ảnh"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busyMessage = "Đang nhập tài liệu…"
        Task {
            defer { busyMessage = nil }
            do {
                let id = try await library.createNotebook(fromDocument: url)
                state.open(id, library: library)
            } catch {
                state.errorMessage = error.localizedDescription
            }
        }
    }
}

struct NotebookCard: View {
    let meta: NotebookMeta
    let thumbnailURL: URL
    let version: Int

    @State private var thumb: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.white)
                if let img = thumb {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .padding(6)
                } else {
                    Image(systemName: "book.closed")
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 230)
            .overlay(alignment: .topLeading) {
                if meta.kind == .whiteboard {
                    Text("Bảng trắng")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.85)))
                        .foregroundStyle(.white)
                        .padding(8)
                }
            }
            .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
            .task(id: "\(meta.id)-\(version)") {
                // Đọc thumb.png ngoài main thread, không đọc đĩa trong body.
                let url = thumbnailURL
                let img = await Task.detached(priority: .utility) { NSImage(contentsOf: url) }.value
                if !Task.isCancelled { thumb = img }
            }

            Text(meta.title)
                .font(.headline)
                .lineLimit(1)
            Text("\(meta.kind == .whiteboard ? "Bảng trắng" : "\(meta.pageCount) trang") · \(meta.modified.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

struct NewNotebookSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var style: PaperStyle = .lined
    @State private var size: PageSizePreset = .a4Portrait
    @State private var paper: RGBA = .white
    let onCreate: (String, PaperStyle, PageSizePreset, RGBA) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Sổ tay mới").font(.title2.bold())
            TextField("Tên sổ tay (vd: Giải tích 2)", text: $title)
                .textFieldStyle(.roundedBorder)

            Text("Mẫu giấy").font(.headline)
            HStack(spacing: 12) {
                ForEach(PaperStyle.allCases) { s in
                    PaperPreview(style: s, selected: s == style)
                        .onTapGesture { style = s }
                }
            }

            Picker("Khổ giấy", selection: $size) {
                ForEach(PageSizePreset.allCases) { Text($0.title).tag($0) }
            }
            Picker("Màu giấy", selection: $paper) {
                Text("Trắng").tag(RGBA.white)
                Text("Kem").tag(RGBA.cream)
                Text("Xám nhạt").tag(RGBA.paperGray)
            }
            .pickerStyle(.segmented)

            HStack {
                Spacer()
                Button("Huỷ") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Tạo") {
                    onCreate(title, style, size, paper)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}

struct PaperPreview: View {
    let style: PaperStyle
    let selected: Bool

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: PaperPreview.image(style))
                .resizable()
                .aspectRatio(595.0 / 842.0, contentMode: .fit)
                .frame(height: 110)
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(selected ? Color.accentColor : Color.gray.opacity(0.4), lineWidth: selected ? 3 : 1)
                )
            Text(style.title).font(.caption)
        }
        .contentShape(Rectangle())
    }

    static func image(_ style: PaperStyle) -> NSImage {
        let page = Page(size: PageSizePreset.a4Portrait.size, background: .paper(style))
        if let cg = PageRenderer.renderImage(page, assets: nil, scale: 0.3) {
            return NSImage(cgImage: cg, size: NSSize(width: 178, height: 252))
        }
        return NSImage(size: NSSize(width: 178, height: 252))
    }
}
