import Combine
import Foundation
import InkNoteCore

/// Vùng chính của thư viện: các mục sổ, hoặc Cài đặt.
enum LibraryPane { case browse, settings }

/// Một tab: thư viện | đang mở sổ X | sổ đang mở. Giữ trạng thái riêng của tab (sheet sổ mới, lỗi, mục/tìm/sắp xếp
/// của thư viện, vùng Cài đặt). Tab chuyển được giữa các cửa sổ, editor đi theo.
@MainActor
final class TabModel: ObservableObject, Identifiable {
    enum Content { case library, opening(UUID), editor(NotebookEditor) }

    enum Kind {
        case library, notebook, whiteboard
        var symbol: String {
            switch self {
            case .library: return "square.grid.2x2"
            case .notebook: return "book.closed"
            case .whiteboard: return "scribble.variable"
            }
        }
    }

    /// Thao tác đóng đã thất bại vì lưu lỗi (để "Đóng không lưu" lặp lại đúng thao tác đó với `force`).
    enum PendingClose { case backToLibrary, closeTab, closeWindow, quit }

    static let libraryTitle = "Thư viện"
    static let untitled = "Không tên"
    private static let sortKey = "librarySort"

    let id: UUID
    @Published private(set) var content: Content = .library
    @Published private(set) var title = TabModel.libraryTitle
    @Published private(set) var kind: Kind = .library
    /// Tên và loại tab hiện trên thanh tab khi tab đang đóng (`InkWindowController.closeTab`): đặt trước khi tab quay về
    /// thư viện, để tab đang co trên thanh vẫn mang tên / biểu tượng của sổ đã đóng, không thành "Thư viện".
    @Published var closingDisplay: (title: String, kind: Kind)?
    /// Gương của `editor.busyMessage != nil` (để menu lệnh và thanh tab tự cập nhật).
    @Published private(set) var isBusy = false
    @Published var showNewNotebookSheet = false
    @Published var errorMessage: String?
    /// Thông báo "Có lỗi" kèm nút "Đóng không lưu"; `action` là thao tác đã thất bại.
    @Published var closeFailure: (message: String, action: PendingClose)?
    /// Vùng chính của tab thư viện: xem sổ theo mục, hay Cài đặt (thanh bên vẫn hiện). Theo tab, không lưu khi mở lại app.
    @Published var libraryPane: LibraryPane = .browse
    /// Đặt mục (bấm một mục ở thanh bên) thì rời Cài đặt.
    @Published var librarySection: LibrarySection = .all {
        didSet { libraryPane = .browse }
    }
    @Published var libraryQuery = ""
    @Published var librarySort: LibrarySort {
        didSet { UserDefaults.standard.set(librarySort.rawValue, forKey: Self.sortKey) }
    }

    /// View của tab (dựng khi tab được chọn lần đầu), đi theo tab khi chuyển cửa sổ. Không `@Published`.
    var view: TabViewHost?
    /// Lần cuối tab được chọn hoặc bỏ chọn (để bỏ view của tab nền rảnh lâu). Không `@Published`.
    var lastViewed = Date()

    private var editorWatch: Set<AnyCancellable> = []

    init(id: UUID = UUID()) {
        self.id = id
        librarySort = UserDefaults.standard.string(forKey: Self.sortKey).flatMap(LibrarySort.init(rawValue:)) ?? .modified
    }

    var editor: NotebookEditor? {
        if case .editor(let e) = content { return e }
        return nil
    }

    /// Sổ của tab: `.opening(id)` → id, `.editor(e)` → `e.id`, `.library` → nil.
    var notebookID: UUID? {
        switch content {
        case .library: return nil
        case .opening(let id): return id
        case .editor(let e): return e.id
        }
    }

    var isLibrary: Bool {
        if case .library = content { return true }
        return false
    }

    func setOpening(_ notebook: UUID, title: String, kind: Kind = .notebook) {
        editorWatch = []
        isBusy = false
        content = .opening(notebook)
        libraryPane = .browse   // quay về thư viện sau khi đóng sổ: xem sổ, không phải Cài đặt
        self.title = Self.displayTitle(title)
        self.kind = kind
    }

    /// Theo dõi trạng thái bận và tiêu đề của editor (tiêu đề cập nhật ở lượt runloop kế tiếp, vì `objectWillChange`
    /// được gửi trước khi giá trị đổi).
    func setEditor(_ editor: NotebookEditor) {
        editorWatch = []
        content = .editor(editor)
        refreshTitle(from: editor)
        isBusy = editor.busyMessage != nil
        editor.$busyMessage.map { $0 != nil }.removeDuplicates()
            .sink { [weak self] busy in self?.isBusy = busy }
            .store(in: &editorWatch)
        editor.objectWillChange
            .sink { [weak self, weak editor] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let editor, self.editor === editor else { return }
                        self.refreshTitle(from: editor)
                    }
                }
            }
            .store(in: &editorWatch)
    }

    func setLibrary() {
        editorWatch = []
        isBusy = false
        content = .library
        title = Self.libraryTitle
        kind = .library
    }

    private func refreshTitle(from editor: NotebookEditor) {
        let t = Self.displayTitle(editor.notebook.title)
        if title != t { title = t }
        let k: Kind = editor.notebook.isWhiteboard ? .whiteboard : .notebook
        if kind != k { kind = k }
    }

    private static func displayTitle(_ raw: String) -> String { raw.isEmpty ? untitled : raw }
}
