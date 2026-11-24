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
        .ignoresSafeArea(.container, edges: .top)   // tràn viền dưới thanh tiêu đề ẩn
        .onChange(of: state.editor?.id) {
            if let w = NSApp.windows.first(where: { $0.standardWindowButton(.closeButton) != nil && $0.isVisible }) {
                TrafficLights.layoutSoon(in: w)
            }
        }
        .background(Theme.canvasBackground)
        .background { WindowConfigurator() }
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

/// Thư viện: thanh bên (mục + đếm) và vùng chính (đầu trang + lưới thẻ / trạng thái trống).
struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState
    @State private var section: LibrarySection = .all
    @State private var query = ""
    @AppStorage("librarySort") private var sort: LibrarySort = .modified
    @State private var renaming: NotebookMeta?
    @State private var renameText = ""
    @State private var pendingDelete: NotebookMeta?

    var body: some View {
        let now = Date()
        let items = LibraryFilter.filter(library.notebooks, section: section, query: query, sort: sort, now: now)
        let counts = LibraryFilter.counts(library.notebooks, now: now)
        HStack(spacing: 0) {
            LibrarySidebar(section: $section, counts: counts, root: library.root)
            VStack(spacing: 0) {
                LibraryHeader(section: section, count: items.count, query: $query, sort: $sort,
                              busy: state.libraryBusyMessage != nil,
                              onNewNotebook: newNotebook, onNewWhiteboard: newWhiteboard, onImport: importDocument)
                if items.isEmpty {
                    LibraryEmptyState(section: section, query: query,
                                      onNewNotebook: newNotebook, onNewWhiteboard: newWhiteboard,
                                      onImport: importDocument, onClearSearch: { query = "" })
                } else {
                    LibraryGrid(items: items, library: library, actions: actions(for:))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvasBackground)
        }
        .overlay {
            if let message = state.libraryBusyMessage { BusyOverlay(message: message) }
        }
        .alert("Đổi tên", isPresented: Binding(get: { renaming != nil },
                                              set: { if !$0 { renaming = nil } })) {
            TextField("Tên", text: $renameText)
            Button("Lưu") {
                if let r = renaming { library.rename(r.id, to: renameText) }
                renaming = nil
            }
            Button("Huỷ", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Xoá “\(pendingDelete?.title ?? "")”?",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { nb in
            Button("Chuyển vào Thùng rác", role: .destructive) { library.delete(nb.id) }
        } message: { nb in
            Text("“\(nb.title)” sẽ được chuyển vào Thùng rác của macOS, bạn vẫn khôi phục được.")
        }
    }

    private func actions(for nb: NotebookMeta) -> CardActions {
        CardActions(open: { state.open(nb.id, library: library) },
                    rename: { renameText = nb.title; renaming = nb },
                    duplicate: { library.duplicate(nb.id) },
                    delete: { pendingDelete = nb })
    }

    private func newNotebook() { state.showNewNotebookSheet = true }
    private func newWhiteboard() { state.newWhiteboard(library: library) }
    private func importDocument() { state.importAsNotebook(library: library) }
}
