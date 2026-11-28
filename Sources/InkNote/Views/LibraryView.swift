import AppKit
import InkNoteCore
import SwiftUI

/// Thư viện: thanh bên (mục + đếm) và vùng chính (đầu trang + lưới thẻ / trạng thái trống).
/// Mục, ô tìm và kiểu sắp xếp thuộc về tab (giữ khi chuyển tab).
struct LibraryView: View {
    @ObservedObject var tab: TabModel
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var manager: WindowManager
    /// Quan sát bảng sổ đang mở để `isOpenElsewhere` (huy hiệu "Đang mở") làm mới.
    @ObservedObject private var registry: OpenNotebookRegistry
    /// Truy vấn đã debounce (~150 ms) — chỉ giá trị này mới kích hoạt lọc lại.
    @State private var debouncedQuery: String
    @State private var result: Result?
    @State private var renaming: NotebookMeta?
    @State private var renameText = ""
    @State private var pendingPurge: TrashedNotebook?
    @State private var confirmEmptyTrash = false
    @State private var dropTargeted = false
    @Environment(\.tabIsSelected) private var isSelected

    init(tab: TabModel) {
        _registry = ObservedObject(wrappedValue: WindowManager.shared.registry)
        _tab = ObservedObject(wrappedValue: tab)
        _debouncedQuery = State(initialValue: tab.libraryQuery)   // dựng lại view khi chuyển tab: lọc ngay, không chờ debounce
    }

    private var section: LibrarySection { tab.librarySection }
    /// Vùng chính đang hiện Cài đặt (đầu trang thư viện ẩn, các mục ở thanh bên không chọn).
    private var showsSettings: Bool { tab.libraryPane == .settings }
    private var query: String { tab.libraryQuery }
    private var sort: LibrarySort { tab.librarySort }
    /// Tác vụ thư viện đang chạy (ở bất kỳ tab nào) → khoá tạo, nhập, đổi tên, nhân bản, xoá.
    private var libraryBusy: Bool { manager.libraryBusy != nil }

    /// Kết quả lọc đã nhớ: chỉ tính lại khi danh sách sổ / mục / truy vấn (debounce) / kiểu sắp xếp đổi, không trong `body`.
    private struct Result {
        var index: LibraryIndex
        var items: [NotebookMeta]
        var trash: [TrashedNotebook]
        var counts: [LibrarySection: Int]
    }

    private func recompute(rebuildIndex: Bool) {
        let index = (rebuildIndex || result == nil) ? LibraryIndex(library.notebooks) : result!.index
        let now = Date()
        result = Result(index: index,
                        items: index.filter(section: section, query: debouncedQuery, sort: sort, now: now),
                        trash: LibraryFilter.filterTrash(library.trashed, query: debouncedQuery),
                        counts: index.counts(trashCount: library.trashed.count, now: now))
    }

    var body: some View {
        // Khung hình đầu tiên (trước onAppear) tính trực tiếp để không nháy trạng thái trống.
        let r = result ?? {
            let index = LibraryIndex(library.notebooks)
            let now = Date()
            return Result(index: index, items: index.filter(section: section, query: debouncedQuery, sort: sort, now: now),
                          trash: LibraryFilter.filterTrash(library.trashed, query: debouncedQuery),
                          counts: index.counts(trashCount: library.trashed.count, now: now))
        }()
        let items = r.items
        let trash = r.trash
        let counts = r.counts
        let inTrash = section == .trash
        let now = Date()
        HStack(spacing: 0) {
            LibrarySidebar(section: $tab.librarySection, counts: counts, showsSettings: showsSettings,
                           onSettings: { tab.libraryPane = .settings })
            Group {
                if showsSettings {
                    // Bắt đầu dưới thanh tab: nội dung cuộn không lộ ra sau tab đang chọn (cùng màu nền).
                    ScrollView { SettingsView(settings: .shared, login: .shared) }
                        .padding(.top, Theme.Chrome.tabBarHeight)
                } else {
                    browsePane(items: items, trash: trash, inTrash: inTrash, now: now)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvasBackground)
        }
        .onAppear { recompute(rebuildIndex: true) }
        .onChange(of: library.notebooks) { recompute(rebuildIndex: true) }
        .onChange(of: library.trashed) { recompute(rebuildIndex: false) }
        .onChange(of: section) { recompute(rebuildIndex: false) }
        .onChange(of: sort) { recompute(rebuildIndex: false) }
        .onChange(of: debouncedQuery) { recompute(rebuildIndex: false) }
        .task(id: query) {
            if query.isEmpty { debouncedQuery = ""; return }   // xoá ô tìm: cập nhật ngay
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { debouncedQuery = query }
        }
        .overlay {
            if let busy = manager.libraryBusy, busy.tab == tab.id { BusyOverlay(message: busy.message) }
        }
        .alert("Đổi tên", isPresented: Binding(get: { renaming != nil },
                                              set: { if !$0 { renaming = nil } }).whenSelected(isSelected)) {
            TextField("Tên", text: $renameText)
            Button("Lưu") {
                if let r = renaming {
                    let text = renameText
                    if !manager.refuseIfLibraryBusy(tab), !refuseIfOpen(r.id) {
                        manager.runLibraryTask("Đang đổi tên…", from: tab, notebook: r.id) { await library.rename(r.id, to: text) }
                    }
                }
                renaming = nil
            }
            Button("Huỷ", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Xoá vĩnh viễn “\(pendingPurge.map { $0.meta.title.isEmpty ? TabModel.untitled : $0.meta.title } ?? "")”?",
                            isPresented: Binding(get: { pendingPurge != nil },
                                                 set: { if !$0 { pendingPurge = nil } }).whenSelected(isSelected),
                            presenting: pendingPurge) { item in
            Button("Xoá vĩnh viễn", role: .destructive) { manager.purgeFromTrash(item.id, from: tab) }
        } message: { _ in
            Text("Sổ sẽ rời InkNote và được chuyển vào Thùng rác của macOS.")
        }
        .confirmationDialog("Dọn sạch Đã xoá gần đây?",
                            isPresented: $confirmEmptyTrash.whenSelected(isSelected)) {
            Button("Dọn sạch", role: .destructive) { manager.emptyTrash(from: tab) }
        } message: {
            Text("\(library.trashed.count) mục sẽ rời InkNote và được chuyển vào Thùng rác của macOS.")
        }
    }

    /// Đầu trang + lưới thẻ / trạng thái trống của mục đang chọn; nhận file thả vào để nhập.
    private func browsePane(items: [NotebookMeta], trash: [TrashedNotebook], inTrash: Bool, now: Date) -> some View {
        VStack(spacing: 0) {
            LibraryHeader(section: section, count: inTrash ? trash.count : items.count,
                          query: $tab.libraryQuery, sort: $tab.librarySort,
                          busy: libraryBusy, overlayBlocked: manager.isChangingLibrary,
                          onNewNotebook: newNotebook, onNewWhiteboard: newWhiteboard, onImport: importDocument,
                          canEmptyTrash: !library.trashed.isEmpty, onEmptyTrash: { confirmEmptyTrash = true })
            if inTrash ? trash.isEmpty : items.isEmpty {
                LibraryEmptyState(section: section, query: debouncedQuery,
                                  onNewNotebook: newNotebook, onNewWhiteboard: newWhiteboard,
                                  onImport: importDocument, onClearSearch: { tab.libraryQuery = "" })
            } else if inTrash {
                LibraryGrid(items: trash) { item in
                    TrashCard(item: item, thumbnailURL: library.trashThumbnailURL(for: item.id),
                              version: library.thumbnailVersion, now: now, actions: trashActions(for: item))
                }
            } else {
                LibraryGrid(items: items) { nb in
                    NotebookCard(meta: nb, thumbnailURL: library.thumbnailURL(for: nb.id),
                                 version: library.thumbnailVersion, actions: actions(for: nb))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvasBackground)
        // Thả file vào thư viện: mỗi tài liệu → một sổ, mọi ảnh → một bảng trắng.
        .dropDestination(for: URL.self) { urls, _ in
            manager.importDroppedFiles(urls, from: tab)
            return !urls.isEmpty
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: Theme.Radius.md)
                    .fill(Theme.accentSoft.opacity(0.35))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.md).stroke(Theme.accent, lineWidth: 2))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Sổ đã được mở ở một tab nào đó trong lúc hộp thoại đổi tên đang hiện → báo "Đang mở — đóng sổ trước".
    private func refuseIfOpen(_ id: UUID) -> Bool {
        guard registry.owner(of: id) != nil else { return false }
        tab.errorMessage = CardMenuItems.openHint
        return true
    }

    private func actions(for nb: NotebookMeta) -> CardActions {
        CardActions(open: { manager.open(nb.id, in: tab) },
                    openInNewTab: { if let c = manager.controller(containing: tab.id) { manager.openInNewTab(nb.id, from: c) } },
                    openInNewWindow: { manager.openInNewWindow(nb.id) },
                    rename: { if !manager.refuseIfLibraryBusy(tab) { renameText = nb.title; renaming = nb } },
                    duplicate: { duplicate(nb) },
                    delete: { manager.trash(nb.id, from: tab) },
                    isOpenElsewhere: registry.owner(of: nb.id) != nil,
                    isLibraryBusy: libraryBusy)
    }

    private func trashActions(for item: TrashedNotebook) -> TrashCardActions {
        TrashCardActions(restore: { manager.restoreFromTrash(item.id, from: tab) },
                         purge: { if !manager.refuseIfLibraryBusy(tab) { pendingPurge = item } },
                         isLibraryBusy: libraryBusy)
    }

    private func duplicate(_ nb: NotebookMeta) {
        let id = nb.id
        let title = nb.title.isEmpty ? TabModel.untitled : nb.title
        guard !manager.isOpening(id) else {   // sổ đang nạp: chép lúc này sẽ ngoài hàng đợi I/O của nó
            tab.errorMessage = "“\(title)” đang được mở, đợi mở xong rồi nhân bản."
            return
        }
        manager.runLibraryTask("Đang nhân bản…", from: tab) { [tab, library, manager] in
            if !(await library.duplicate(id, flushing: manager.editor(for: id))) {
                tab.errorMessage = "Không lưu được “\(title)” nên chưa nhân bản được."
            }
        }
    }

    private func newNotebook() { if !manager.refuseIfLibraryBusy(tab) { tab.showNewNotebookSheet = true } }
    private func newWhiteboard() { manager.newWhiteboard(from: tab) }
    private func importDocument() { manager.importDocument(from: tab) }
}
