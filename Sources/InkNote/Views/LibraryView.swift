import AppKit
import InkNoteCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState
    /// Khoảng từ đỉnh cửa sổ tới đáy thanh tab hệ thống (0 khi thanh tab ẩn), do `WindowConfigurator` báo lên.
    @State private var tabBarInset: CGFloat = 0

    var body: some View {
        Group {
            if let editor = state.editor {
                EditorView(editor: editor) { state.closeEditor(library: library) }
                    .id(editor.id)
            } else {
                LibraryView()
            }
        }
        .environment(\.tabBarInset, tabBarInset)
        .padding(.top, tabBarInset)                 // thanh tab hiện → thanh trên cùng nằm dưới thanh tab
        .ignoresSafeArea(.container, edges: .top)   // tràn viền dưới thanh tiêu đề ẩn
        .onChange(of: state.editor?.id) {
            if let w = NSApp.windows.first(where: { $0.standardWindowButton(.closeButton) != nil && $0.isVisible }) {
                TrafficLights.layoutSoon(in: w)
            }
        }
        .background(Theme.canvasBackground)
        .background { WindowConfigurator { tabBarInset = $0 } }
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
    /// Truy vấn đã debounce (~150 ms) — chỉ giá trị này mới kích hoạt lọc lại.
    @State private var debouncedQuery = ""
    @State private var result: Result?
    @AppStorage("librarySort") private var sort: LibrarySort = .modified
    @State private var renaming: NotebookMeta?
    @State private var renameText = ""
    @State private var pendingDelete: NotebookMeta?

    /// Kết quả lọc đã nhớ: chỉ tính lại khi danh sách sổ / mục / truy vấn (debounce) / kiểu sắp xếp đổi, không trong `body`.
    private struct Result {
        var index: LibraryIndex
        var items: [NotebookMeta]
        var counts: [LibrarySection: Int]
    }

    private func recompute(rebuildIndex: Bool) {
        let index = (rebuildIndex || result == nil) ? LibraryIndex(library.notebooks) : result!.index
        let now = Date()
        result = Result(index: index,
                        items: index.filter(section: section, query: debouncedQuery, sort: sort, now: now),
                        counts: index.counts(now: now))
    }

    var body: some View {
        // Khung hình đầu tiên (trước onAppear) tính trực tiếp để không nháy trạng thái trống.
        let r = result ?? {
            let index = LibraryIndex(library.notebooks)
            let now = Date()
            return Result(index: index, items: index.filter(section: section, query: debouncedQuery, sort: sort, now: now),
                          counts: index.counts(now: now))
        }()
        let items = r.items
        let counts = r.counts
        HStack(spacing: 0) {
            LibrarySidebar(section: $section, counts: counts, root: library.root)
            VStack(spacing: 0) {
                LibraryHeader(section: section, count: items.count, query: $query, sort: $sort,
                              busy: state.libraryBusyMessage != nil,
                              onNewNotebook: newNotebook, onNewWhiteboard: newWhiteboard, onImport: importDocument)
                if items.isEmpty {
                    LibraryEmptyState(section: section, query: debouncedQuery,
                                      onNewNotebook: newNotebook, onNewWhiteboard: newWhiteboard,
                                      onImport: importDocument, onClearSearch: { query = "" })
                } else {
                    LibraryGrid(items: items, library: library, actions: actions(for:))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvasBackground)
        }
        .onAppear { recompute(rebuildIndex: true) }
        .onChange(of: library.notebooks) { recompute(rebuildIndex: true) }
        .onChange(of: section) { recompute(rebuildIndex: false) }
        .onChange(of: sort) { recompute(rebuildIndex: false) }
        .onChange(of: debouncedQuery) { recompute(rebuildIndex: false) }
        .task(id: query) {
            if query.isEmpty { debouncedQuery = ""; return }   // xoá ô tìm: cập nhật ngay
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { debouncedQuery = query }
        }
        .overlay {
            if let message = state.libraryBusyMessage { BusyOverlay(message: message) }
        }
        .alert("Đổi tên", isPresented: Binding(get: { renaming != nil },
                                              set: { if !$0 { renaming = nil } })) {
            TextField("Tên", text: $renameText)
            Button("Lưu") {
                if let r = renaming {
                    let text = renameText
                    state.runLibraryTask("Đang đổi tên…") { await library.rename(r.id, to: text) }
                }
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
                    duplicate: { state.runLibraryTask("Đang nhân bản…") { await library.duplicate(nb.id) } },
                    delete: { pendingDelete = nb })
    }

    private func newNotebook() { state.showNewNotebookSheet = true }
    private func newWhiteboard() { state.newWhiteboard(library: library) }
    private func importDocument() { state.importAsNotebook(library: library) }
}
