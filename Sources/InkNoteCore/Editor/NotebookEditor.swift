import AppKit
import Combine
import UniformTypeIdentifiers

public enum CanvasCommand {
    case scrollToPage(Int)
    case zoomIn, zoomOut, fitWidth, actualSize
}

/// Trạng thái + mọi thao tác chỉnh sửa của một sổ tay đang mở.
/// Mọi thay đổi đi qua `mutatePage` / `mutatePages` để có undo/redo và tự lưu.
@MainActor
public final class NotebookEditor: ObservableObject {
    // Dữ liệu
    /// Không `@Published`: mỗi nét vẽ sửa `notebook` và sẽ làm cả chrome vẽ lại. Chỉ báo `objectWillChange`
    /// khi thứ chrome đọc đổi (tiêu đề, danh sách/thứ tự trang); nội dung từng trang báo qua `revisionChanges`.
    public var notebook: Notebook {
        willSet {
            if newValue.title != notebook.title || newValue.pages.count != notebook.pages.count
                || !newValue.pages.lazy.map(\.id).elementsEqual(notebook.pages.lazy.map(\.id)) {
                objectWillChange.send()
            }
        }
    }

    /// Giá trị mặc định của một ô bút/hình chưa lưu gì.
    private static let defaultPen: (color: RGBA, width: CGFloat, style: PenStyle) =
        (DefaultPen.builtIn.color, CGFloat(DefaultPen.builtIn.width), DefaultPen.builtIn.style)

    // Công cụ
    @Published public var tool: Tool = .pen {
        didSet { if oldValue != tool { toolDidChange(from: oldValue) } }
    }
    /// Màu/độ dày/kiểu đang vẽ: là giá trị của "ô" đang chọn — công cụ Hình có ô riêng, còn lại là ô của `penStyle`.
    @Published public var penColor: RGBA = NotebookEditor.defaultPen.color { didSet { if oldValue != penColor, !isLoadingSlot { saveSlot(color: penColor) } } }
    @Published public var shapeKind: ShapeKind = .rectangle
    @Published public var penWidth: CGFloat = NotebookEditor.defaultPen.width { didSet { if oldValue != penWidth, !isLoadingSlot { saveSlot(width: penWidth) } } }
    /// Kiểu nét đang vẽ: của ô bút đang chọn, hoặc của ô riêng của công cụ Hình khi `tool == .shape` (bút dạ quang không có kiểu).
    @Published public var penStyle: PenStyle = NotebookEditor.defaultPen.style {
        didSet {
            guard oldValue != penStyle, !isLoadingSlot else { return }
            if tool == .shape {
                penSettings.updateShape(style: penStyle, current: (penColor, penWidth, penStyle))
            } else {
                penSettings.lastPenStyle = penStyle
                loadPenSlot(penStyle)
            }
        }
    }
    /// Đang nạp giá trị của một ô vào `penColor/penWidth/penStyle` — không được ghi ngược xuống store.
    private var isLoadingSlot = false
    /// Kiểu bút của cửa sổ này lúc vào công cụ Hình, để quay lại đúng kiểu đó.
    private var penStyleBeforeShape: PenStyle?
    @Published public var highlighterColor: RGBA = RGBA.highlighterPalette[0] { didSet { if oldValue != highlighterColor { penSettings.updateHighlighter(color: highlighterColor, current: (highlighterColor, highlighterWidth)) } } }
    @Published public var highlighterWidth: CGFloat = 14 { didSet { if oldValue != highlighterWidth { penSettings.updateHighlighter(width: highlighterWidth, current: (highlighterColor, highlighterWidth)) } } }
    /// Mức làm mượt nét (0 = tắt ... 10), nhớ qua các lần mở.
    @Published public var stabilizerLevel: Int = StrokeStabilizer.defaultLevel {
        didSet {
            let c = StrokeStabilizer.clamp(stabilizerLevel)
            if c != stabilizerLevel { stabilizerLevel = c }   // gán trong didSet không kích hoạt lại observer
            if oldValue != c { penSettings.stabilizerLevel = c }
        }
    }
    /// Nơi nhớ bút/dạ quang và màu gần đây (mặc định dùng chung toàn app; test truyền store riêng).
    public let penSettings: PenSettingsStore

    /// Ô độ dày của công cụ đang chọn (`nil` nếu công cụ không có độ dày).
    public var widthSlot: WidthSlot? { WidthSlot.slot(for: tool, penStyle: penStyle) }
    /// Độ dày đang dùng: dạ quang có riêng, còn lại là `penWidth` (công cụ Hình cũng dùng ô riêng qua `penWidth`).
    public var currentWidth: CGFloat { tool == .highlighter ? highlighterWidth : penWidth }
    public func setCurrentWidth(_ w: CGFloat) {
        guard let slot = widthSlot else { return }
        let v = slot.normalized(w)
        if slot == .highlighter { highlighterWidth = v } else { penWidth = v }
    }
    public func favouriteWidths() -> [CGFloat] { widthSlot.map { penSettings.favouriteWidths(for: $0) } ?? [] }
    /// Lưu độ dày đang dùng vào ô yêu thích `index`, rồi báo giao diện vẽ lại các chấm.
    public func saveCurrentWidthAsFavourite(at index: Int) {
        guard let slot = widthSlot else { return }
        penSettings.setFavouriteWidth(currentWidth, at: index, for: slot)
        objectWillChange.send()
    }
    @Published public var straightHighlighter = true
    @Published public var eraserMode: EraserMode = .stroke
    @Published public var eraserSize: CGFloat = 14
    /// Kiểu mặc định cho hộp chữ mới (chuỗi rỗng; mang kiểu cơ sở, nền, căn lề).
    @Published public var textDefaults = TextContent(string: "", fontSize: 16, color: .ink)
    public var textSize: CGFloat {
        get { textDefaults.fontSize }
        set { textDefaults.fontSize = newValue; refreshTextStyleState() }
    }
    public let textStyle = TextStyleState()
    @Published public var usePressure = true

    // Hiển thị
    /// Trạng thái đổi nhanh nằm ở hai đối tượng nhỏ riêng (xem `ViewportState`, `PageCursor`).
    public let viewport = ViewportState()
    public let pageCursor = PageCursor()
    /// Trạng thái lưu (Chưa lưu / Đang lưu / Đã lưu / Lỗi) — đối tượng riêng để không làm editor phát thay đổi.
    public let saveStatus = SaveStatus()
    public var currentPageIndex: Int {
        get { pageCursor.index }
        set { if pageCursor.index != newValue { pageCursor.index = newValue } }
    }
    public var zoom: CGFloat {
        get { viewport.zoom }
        set { if viewport.zoom != newValue { viewport.zoom = newValue } }
    }
    /// Phát id trang mỗi khi nội dung trang đổi (kể cả undo/redo) — thumbnail chỉ nghe trang của mình.
    public let revisionChanges = PassthroughSubject<UUID, Never>()
    @Published public var selection: InkSelection? = nil {
        didSet {
            guard oldValue != selection else { return }
            if let o = oldValue { refresh(o.pageID) }
            if let n = selection { refresh(n.pageID) }
            refreshTextStyleState()
        }
    }
    /// Vùng chọn có hộp chữ không (thanh tuỳ chọn của lasso) — tính lại khi vùng chọn hoặc trang của nó đổi,
    /// không quét phần tử ở mỗi lần editor phát thay đổi.
    @Published public private(set) var selectionHasText = false
    @Published public private(set) var canUndo = false
    /// Sổ ẩn của lớp vẽ màn hình: tài liệu thả/dán thành ảnh trên trang hiện tại (như bảng trắng), không tạo trang.
    public internal(set) var documentsAsImages = false
    @Published public private(set) var canRedo = false
    @Published public var errorMessage: String? = nil

    /// Thông báo đang nhập/xuất tài liệu (nil khi rảnh) — UI có thể hiển thị tiến trình.
    @Published public var busyMessage: String? = nil

    public let id: UUID
    public let folder: URL
    public let assets: AssetStore
    public let commands = PassthroughSubject<CanvasCommand, Never>()
    /// Phát sau mỗi lần ghi thành công của thế hệ hiện tại.
    public let didSave = PassthroughSubject<Void, Never>()
    /// Tăng mỗi khi danh sách trang thay đổi (thêm/xoá/sắp xếp) — canvas dựa vào đây để dàn lại.
    public private(set) var structureVersion = 0
    /// Có thay đổi chưa lưu xuống đĩa.
    public private(set) var isDirty = false

    /// Bước undo: diff theo từng trang, hoặc snapshot khi cấu trúc danh sách trang đổi.
    private enum UndoEntry {
        case page(PageDiff)
        case pages([Page])
    }
    static let undoLimit = 300
    private var undoStack: [UndoEntry] = []
    private var redoStack: [UndoEntry] = []
    private var hosts: [UUID: WeakHost] = [:]
    private var revisions: [UUID: Int] = [:]
    /// Số lần dựng lưới không gian (test hook).
    public private(set) var gridBuildCount = 0
    private var gridCache: [UUID: (grid: SpatialGrid, rev: Int)] = [:]
    private var gesture: (pageID: UUID, snapshot: Page, changed: Bool, dirty: CGRect)?
    private var saveTask: Task<Void, Never>?
    /// Hàng đợi I/O dùng chung theo thư mục sổ: editor đã đóng và editor mở lại cùng một sổ được ghi nối tiếp nhau.
    private let ioQueue: DispatchQueue
    /// Ghi sổ qua journal (chỉ chạy trên `ioQueue`): nối phần đổi so với lần lưu tốt gần nhất, nén khi journal lớn.
    let journalWriter: NotebookJournalWriter
    /// Tăng mỗi khi có thay đổi chưa lưu; chỉ xoá `isDirty` khi bản ghi của đúng thế hệ này thành công.
    private var dirtyGeneration = 0
    private var busyCount = 0
    /// Chỉ dùng trong test: chạy trên hàng đợi I/O ngay trước khi ghi (để làm chậm có chủ đích).
    var beforeWriteHook: (@Sendable () -> Void)?
    public private(set) var isClosed = false

    /// Camera của bảng trắng (lưu ở `camera.json`, không nằm trong notebook.json).
    public private(set) var boardCamera: Camera?
    private var cameraDirty = false
    private var cameraTask: Task<Void, Never>?
    /// Độ trễ gộp lần ghi camera (ns); đổi được trong test.
    var cameraSaveDelay: UInt64 = 800_000_000

    /// Dữ liệu đã đọc/giải mã từ đĩa (làm được ngoài main thread).
    struct LoadedNotebook: Sendable {
        var notebook: Notebook
        var camera: Camera?
        var viewPosition: NotebookViewPosition? = nil
        /// Trạng thái trên đĩa (base + journal) lúc đọc — để lần lưu đầu chỉ nối phần đổi.
        var persisted: PersistedNotebook? = nil
    }

    /// Đọc + giải mã sổ và camera từ `folder` (nặng với bảng 50k nét → gọi nền qua `open`). Có di chuyển camera cũ.
    nonisolated static func loadFromDisk(folder: URL) throws -> LoadedNotebook {
        let persisted = try NotebookIO.readPersisted(from: folder)
        var nb = persisted.notebook
        if nb.pages.isEmpty {
            nb.pages = nb.isWhiteboard
                ? [Page(size: Page.whiteboardNominalSize, background: .paper(.dotted))]
                : [Page(size: PageSizePreset.a4Portrait.size, background: .paper(.lined))]
        }
        var camera: Camera?
        if let cam = CameraFile.read(from: folder) {
            camera = cam
        } else if let legacy = nb.boardCamera?.sanitized {
            // Trường `boardCamera` cũ trong notebook.json: chuyển sang camera.json (lần lưu sổ sau sẽ bỏ trường này).
            camera = legacy
            try? CameraFile.write(legacy, to: folder)
        }
        nb.boardCamera = nil
        let view = nb.isWhiteboard ? nil : ViewPositionFile.read(from: folder)
        return LoadedNotebook(notebook: nb, camera: camera, viewPosition: view, persisted: persisted)
    }

    /// Mở đồng bộ (đọc đĩa trên main) — dùng cho test/công cụ; UI dùng `open(id:library:)`.
    public convenience init(id: UUID, library: LibraryStore, penSettings: PenSettingsStore = .shared,
                            appSettings: AppSettingsStore? = nil) throws {
        let folder = library.folder(for: id)
        self.init(id: id, folder: folder, loaded: try Self.loadFromDisk(folder: folder), penSettings: penSettings,
                  appSettings: appSettings)
    }

    /// Mở sổ: đọc + giải mã trên luồng nền, chỉ dựng editor trên main.
    public static func open(id: UUID, library: LibraryStore, penSettings: PenSettingsStore = .shared,
                            appSettings: AppSettingsStore? = nil) async throws -> NotebookEditor {
        let folder = library.folder(for: id)
        let loaded = try await Task.detached(priority: .userInitiated) { try loadFromDisk(folder: folder) }.value
        return NotebookEditor(id: id, folder: folder, loaded: loaded, penSettings: penSettings, appSettings: appSettings)
    }

    init(id: UUID, folder: URL, loaded: LoadedNotebook, penSettings: PenSettingsStore = .shared,
         appSettings: AppSettingsStore? = nil) {
        self.penSettings = penSettings
        // `nil` = `.shared`, đọc trong thân (đã trên main actor), không ở tham số mặc định (ngữ cảnh nonisolated).
        textDefaults = (appSettings ?? .shared).defaultText
        let style = penSettings.lastPenStyle ?? Self.defaultPen.style
        penStyle = style
        if let p = penSettings.pen(for: style) { penColor = p.color; penWidth = p.width }
        stabilizerLevel = StrokeStabilizer.clamp(penSettings.stabilizerLevel ?? StrokeStabilizer.defaultLevel)
        if let h = penSettings.highlighter { highlighterColor = h.color; highlighterWidth = h.width }
        self.id = id
        self.folder = folder
        self.boardCamera = loaded.camera
        self.viewPosition = loaded.viewPosition
        self.notebook = loaded.notebook
        self.assets = AssetStore(notebookFolder: folder)
        self.ioQueue = Self.ioQueue(for: folder)
        self.journalWriter = NotebookJournalWriter(folder: folder, persisted: loaded.persisted)
        textStyle.setIfChanged(current: textDefaults.styles(in: nil), align: textDefaults.align)
    }

    private nonisolated(unsafe) static var ioQueues: [String: DispatchQueue] = [:]
    private static let ioQueuesLock = NSLock()
    private static func ioQueue(for folder: URL) -> DispatchQueue {
        ioQueuesLock.lock()
        defer { ioQueuesLock.unlock() }
        let key = folder.standardizedFileURL.path
        if let q = ioQueues[key] { return q }
        let q = DispatchQueue(label: "inknote.save.\(folder.lastPathComponent)", qos: .utility)
        ioQueues[key] = q
        return q
    }

    // MARK: - Lookup

    public func pageIndex(_ id: UUID) -> Int? { notebook.pages.firstIndex { $0.id == id } }
    public func page(_ id: UUID) -> Page? { pageIndex(id).map { notebook.pages[$0] } }
    public var currentPage: Page? {
        notebook.pages.indices.contains(currentPageIndex) ? notebook.pages[currentPageIndex] : notebook.pages.first
    }

    // MARK: - Canvas registry

    /// Số thứ tự thay đổi của trang (tăng mỗi lần nội dung đổi, kể cả undo/redo) — khoá cache thumbnail/tile.
    public func revision(of pageID: UUID) -> Int { revisions[pageID] ?? 0 }
    /// Bảng trắng: tâm khung nhìn hiện tại (toạ độ thế giới) — nơi đặt ảnh/chữ khi không có điểm cụ thể.
    public var viewportCenter: CGPoint? = nil
    /// Clipboard dùng cho cắt/chép/dán (mặc định là clipboard hệ thống; test dùng pasteboard đặt tên riêng).
    public var pasteboard: NSPasteboard = .general
    /// Chuỗi dán lặp lại của cùng một lần chép: `changeCount` của pasteboard, trang đích và số lần đã dán lên trang đó.
    private var pasteChain: (changeCount: Int, pageID: UUID, count: Int)? = nil
    /// Vị trí nhìn gần nhất của sổ tay (đọc từ `view.json` khi mở; canvas cập nhật khi cuộn/phóng/bị thu hồi);
    /// canvas mới dựng khôi phục từ đây. Không @Published: không cần vẽ lại chrome.
    public private(set) var viewPosition: NotebookViewPosition?
    private var viewPositionDirty = false
    private var viewPositionTask: Task<Void, Never>?
    public func register(_ host: PageCanvasHost) { hosts[host.pageID] = WeakHost(host) }
    public func unregister(pageID: UUID) { hosts[pageID] = nil }
    public func refresh(_ pageID: UUID) { hosts[pageID]?.host?.setNeedsRedraw(nil) }
    public func refreshAll() { for h in hosts.values { h.host?.setNeedsRedraw(nil) } }

    public func setCurrentPage(_ pageID: UUID) {
        if let i = pageIndex(pageID), i != currentPageIndex { currentPageIndex = i }
    }

    public func endAllTextEditing() {
        for h in hosts.values { h.host?.commitTextEditing() }
    }

    /// Ghi riêng trường vừa đổi vào ô đang chọn (Hình hoặc kiểu bút hiện tại).
    private func saveSlot(color: RGBA? = nil, width: CGFloat? = nil) {
        if tool == .shape {
            penSettings.updateShape(color: color, width: width, current: (penColor, penWidth, penStyle))
        } else {
            penSettings.updatePen(penStyle, color: color, width: width, current: (penColor, penWidth))
        }
    }

    /// Nạp lại ô bút/hình đang dùng từ kho (sau khi kho bị đặt lại), không ghi ngược.
    public func reloadPenSlot() {
        if tool == .shape { loadShapeSlot() } else { loadPenSlot(penSettings.lastPenStyle ?? Self.defaultPen.style) }
    }

    /// Nạp màu/độ dày đã nhớ của một kiểu bút (chưa có thì mặc định) mà không ghi ngược.
    private func loadPenSlot(_ style: PenStyle) {
        isLoadingSlot = true
        defer { isLoadingSlot = false }
        penStyle = style
        let r = penSettings.pen(for: style)
        penColor = r?.color ?? Self.defaultPen.color
        penWidth = r?.width ?? Self.defaultPen.width
    }

    /// Nạp ô của công cụ Hình (chưa có thì mặc định) mà không ghi ngược.
    private func loadShapeSlot() {
        isLoadingSlot = true
        defer { isLoadingSlot = false }
        let r = penSettings.shape
        penColor = r?.color ?? Self.defaultPen.color
        penWidth = r?.width ?? Self.defaultPen.width
        penStyle = r?.style ?? Self.defaultPen.style
    }

    /// Chọn một nút trên thanh công cụ dọc.
    public func select(_ item: RailItem) {
        switch item {
        case .pen(let s):
            tool = .pen
            // Cùng kiểu thì `penStyle` không đổi nên didSet không nạp lại: đọc lại ô từ store (cửa sổ khác có thể đã đổi màu).
            if penStyle == s { loadPenSlot(s) } else { penStyle = s }
        case .highlighter: tool = .highlighter
        case .tool(let t): tool = t
        }
    }

    public func isSelected(_ item: RailItem) -> Bool {
        switch item {
        case .pen(let s): return tool == .pen && penStyle == s
        case .highlighter: return tool == .highlighter
        case .tool(let t): return tool == t
        }
    }

    private func toolDidChange(from old: Tool) {
        // Vào Hình: nạp ô Hình; rời Hình: nạp lại ô của kiểu bút gần nhất.
        // Kiểu bút của chính cửa sổ này được nhớ trong bộ nhớ, không lấy `lastPenStyle` chung (cửa sổ khác có thể đã đổi).
        if tool == .shape { penStyleBeforeShape = penStyle; loadShapeSlot() }
        else if old == .shape { loadPenSlot(penStyleBeforeShape ?? penSettings.lastPenStyle ?? Self.defaultPen.style) }
        endAllTextEditing()
        if old == .lasso { selection = nil }
        for h in hosts.values { h.host?.toolChanged() }
    }

    // MARK: - Mutation core + undo

    private func pushUndo(_ e: UndoEntry) {
        undoStack.append(e)
        if undoStack.count > Self.undoLimit { undoStack.removeFirst(undoStack.count - Self.undoLimit) }
        redoStack.removeAll()
        updateUndoFlags()
    }

    private func updateUndoFlags() {
        if canUndo != !undoStack.isEmpty { canUndo = !undoStack.isEmpty }
        if canRedo != !redoStack.isEmpty { canRedo = !redoStack.isEmpty }
    }

    /// `dirty`: vùng thay đổi (nil = cả trang; `.null` = không có gì cần vẽ lại).
    private func pageDidChange(_ id: UUID, dirty: CGRect? = nil) {
        revisions[id, default: 0] += 1
        if selection?.pageID == id { refreshSelectionHasText() }
        revisionChanges.send(id)
        // Host luôn được báo khi nội dung đổi: `.null`/không rõ → cả nội dung trang (nil).
        let d = (dirty?.isNull ?? false) ? nil : dirty
        hosts[id]?.host?.setNeedsRedraw(d)
        scheduleSave()
    }

    private func structureDidChange() {
        structureVersion += 1
        for p in notebook.pages { revisions[p.id, default: 0] += 1; revisionChanges.send(p.id) }
        currentPageIndex = max(0, min(currentPageIndex, notebook.pages.count - 1))
        refreshAll()
        scheduleSave()
    }

    /// Chỉnh sửa một trang; undo lưu `PageDiff` (không có thay đổi thì không tạo bước undo).
    public func mutatePage(_ id: UUID, _ body: (inout Page) -> Void) {
        guard let i = pageIndex(id) else { return }
        let resume = suspendGesture()
        defer { resumeGesture(resume) }
        let old = notebook.pages[i]
        body(&notebook.pages[i])
        guard let diff = PageDiff.make(old: old, new: notebook.pages[i]) else { return }
        pushUndo(.page(diff))
        pageDidChange(id, dirty: diff.affectedBounds)
    }

    /// Một thao tác khác xen vào giữa cử chỉ tẩy: chốt phần đã tẩy thành bước undo riêng trước,
    /// để diff của cử chỉ không chứa lẫn thay đổi của thao tác kia (tránh ghi hai lần → trùng nét khi undo).
    private func suspendGesture() -> UUID? {
        guard let g = gesture else { return nil }
        endGesture()
        return g.pageID
    }

    private func resumeGesture(_ pageID: UUID?) {
        if let pageID { beginGesture(on: pageID) }
    }

    /// Thay đổi cấu trúc danh sách trang — undo bằng snapshot cả danh sách (Page là CoW nên rẻ).
    public func mutatePages(_ body: (inout [Page]) -> Void) {
        let old = notebook.pages
        var pages = notebook.pages
        body(&pages)
        guard !pages.isEmpty else { return }
        let resume = suspendGesture()
        defer { resumeGesture(resume) }
        selection = nil
        notebook.pages = pages
        pushUndo(.pages(old))
        structureDidChange()
    }

    /// Thêm trang không tạo bước undo (lớp vẽ màn hình: không có giao diện danh sách trang nên không có snapshot `.pages` bị đè).
    func appendPagesWithoutUndo(_ pages: [Page]) {
        guard !pages.isEmpty else { return }
        notebook.pages.append(contentsOf: pages)
        structureDidChange()
    }

    /// Đổi cỡ trang không tạo bước undo.
    func resizePageWithoutUndo(_ id: UUID, to size: CGSize) {
        guard let i = pageIndex(id), notebook.pages[i].size != size else { return }
        notebook.pages[i].size = size
        structureDidChange()
    }

    public func undo() {
        endAllTextEditing()
        let resume = suspendGesture()
        defer { resumeGesture(resume) }
        guard let e = undoStack.popLast() else { return }
        redoStack.append(perform(e, forward: false))
        updateUndoFlags()
    }

    public func redo() {
        endAllTextEditing()
        let resume = suspendGesture()
        defer { resumeGesture(resume) }
        guard let e = redoStack.popLast() else { return }
        undoStack.append(perform(e, forward: true))
        updateUndoFlags()
    }

    /// Thực hiện một bước và trả về bước ngược lại để đẩy vào stack đối diện.
    private func perform(_ e: UndoEntry, forward: Bool) -> UndoEntry {
        selection = nil
        switch e {
        case .page(let d):
            guard let i = pageIndex(d.pageID) else { return e }
            if forward { d.apply(&notebook.pages[i]) } else { d.revert(&notebook.pages[i]) }
            pageDidChange(d.pageID, dirty: d.affectedBounds)
            return e   // diff đối xứng: dùng lại chính nó cho chiều ngược lại
        case .pages(let ps):
            let cur = notebook.pages
            notebook.pages = ps
            structureDidChange()
            return .pages(cur)
        }
    }

    /// Thao tác liên tục (tẩy) — chỉ ghi một bước undo khi kết thúc.
    /// Snapshot đầu cử chỉ giữ tham chiếu (CoW); khi kết thúc tính `PageDiff` và bỏ snapshot.
    public func beginGesture(on pageID: UUID) {
        guard let p = page(pageID) else { return }
        gesture = (pageID, p, false, .null)
    }

    public func endGesture() {
        guard let g = gesture else { return }
        gesture = nil
        guard g.changed, let i = pageIndex(g.pageID) else { return }
        let diff = PageDiff.make(old: g.snapshot, new: notebook.pages[i])
        if let diff { pushUndo(.page(diff)) }
        // Không có diff (kết quả cuối y hệt ban đầu): vùng đã tẩy trong cử chỉ vẫn phải vẽ lại.
        pageDidChange(g.pageID, dirty: diff.map { $0.affectedBounds } ?? (g.dirty.isNull ? nil : g.dirty))
    }

    // MARK: - Spatial index

    /// Chỉ số các nét (tăng dần) có thể giao với `rect` — dùng cho vẽ, tẩy và lasso.
    /// Lưới được cache theo revision của trang; thêm nét cập nhật tăng dần, mọi thay đổi khác → dựng lại khi cần.
    public func strokeIndices(on pageID: UUID, in rect: CGRect) -> [Int] {
        guard let i = pageIndex(pageID) else { return [] }
        let strokes = notebook.pages[i].strokes
        let rev = revisions[pageID] ?? 0
        if let c = gridCache[pageID], c.rev == rev, c.grid.count == strokes.count {
            return c.grid.query(rect)
        }
        // Đang kéo tẩy trên trang này: nét đổi liên tục, không dựng lại lưới mỗi mẫu —
        // quét tuyến tính hộp bao (rẻ hơn nhiều), lưới dựng lại một lần sau khi kết thúc cử chỉ.
        if gesture?.pageID == pageID {
            return strokes.indices.filter { strokes[$0].bounds.intersects(rect) }
        }
        return spatialIndex(on: pageID).query(rect)
    }

    /// Lưới không gian của trang (cache theo revision, dùng chung với `strokeIndices`) — cho snapshot tile nền.
    public func spatialIndex(on pageID: UUID) -> SpatialGrid {
        guard let i = pageIndex(pageID) else { return SpatialGrid() }
        let strokes = notebook.pages[i].strokes
        let rev = revisions[pageID] ?? 0
        if let c = gridCache[pageID], c.rev == rev, c.grid.count == strokes.count { return c.grid }
        var g = SpatialGrid()
        g.build(from: strokes)
        gridBuildCount += 1
        gridCache[pageID] = (g, rev)
        return g
    }

    // MARK: - Ink

    public func addStroke(_ s: Stroke, to pageID: UUID) {
        guard let i = pageIndex(pageID) else { return }
        let before = revisions[pageID] ?? 0
        let index = notebook.pages[i].strokes.count
        notebook.pages[i].strokes.append(s)
        pushUndo(.page(PageDiff.appendStroke(s, at: index, pageID: pageID)))
        pageDidChange(pageID, dirty: s.bounds.insetBy(dx: -(s.width * 2 + 2), dy: -(s.width * 2 + 2)))
        // Lấy hẳn bản cache ra khỏi dictionary để append không phải sao chép lưới (CoW).
        if var c = gridCache.removeValue(forKey: pageID), c.rev == before, c.grid.count == index {
            c.grid.append(index: index, bounds: s.bounds)
            gridCache[pageID] = (c.grid, before + 1)
        }
    }

    /// Trả về vùng cần vẽ lại (nil nếu không có gì bị tẩy).
    public func erase(on pageID: UUID, samples: [CGPoint], radius: CGFloat) -> CGRect? {
        guard let i = pageIndex(pageID), !samples.isEmpty else { return nil }
        var hit = CGRect.null
        for s in samples { hit = hit.union(CGRect(x: s.x - radius, y: s.y - radius, width: radius * 2, height: radius * 2)) }

        let strokes = notebook.pages[i].strokes
        var replacements: [Int: [Stroke]] = [:]
        var dirty = CGRect.null
        for idx in strokeIndices(on: pageID, in: hit) {
            let s = strokes[idx]
            guard s.bounds.intersects(hit) else { continue }
            let r = radius + s.width / 2
            switch eraserMode {
            case .stroke:
                if StrokeOps.hits(s, samples: samples, radius: r) {
                    dirty = dirty.union(s.bounds)
                    replacements[idx] = []
                }
            case .partial:
                if let pieces = StrokeOps.erase(s, samples: samples, radius: r) {
                    dirty = dirty.union(s.bounds)
                    replacements[idx] = pieces
                }
            }
        }
        guard !dirty.isNull else { return nil }
        var result: [Stroke] = []
        result.reserveCapacity(strokes.count)
        for (idx, s) in strokes.enumerated() {
            if let pieces = replacements[idx] { result.append(contentsOf: pieces) } else { result.append(s) }
        }
        notebook.pages[i].strokes = result
        gridCache[pageID] = nil
        revisions[pageID, default: 0] += 1   // nội dung đổi: tile/thumbnail theo revision phải làm mới
        revisionChanges.send(pageID)
        if gesture?.pageID == pageID {
            let acc = gesture?.dirty ?? .null
            gesture?.changed = true
            gesture?.dirty = acc.union(dirty)
        }
        hosts[pageID]?.host?.setNeedsRedraw(dirty)   // mọi đổi revision đều báo host một vùng thật
        markDirty()   // đóng/thoát giữa lúc kéo tẩy vẫn lưu phần đã tẩy
        return dirty
    }

    // MARK: - Selection

    public func select(on pageID: UUID, strokes: Set<UUID>, elements: Set<UUID>) {
        if strokes.isEmpty && elements.isEmpty {
            selection = nil
        } else {
            selection = InkSelection(pageID: pageID, strokeIDs: strokes, elementIDs: elements)
        }
    }

    public func clearSelection() { if selection != nil { selection = nil } }

    public func selectionBounds() -> CGRect? {
        guard let sel = selection, let p = page(sel.pageID) else { return nil }
        var r = CGRect.null
        for s in p.strokes where sel.strokeIDs.contains(s.id) { r = r.union(s.bounds) }
        for e in p.elements where sel.elementIDs.contains(e.id) { r = r.union(e.frame) }
        return r.isNull ? nil : r
    }

    /// Như `selectionBounds` nhưng gồm cả phần nền hộp chữ nới ra — dùng để làm bẩn/vẽ lại tile.
    public func selectionVisualBounds() -> CGRect? {
        guard let sel = selection, let p = page(sel.pageID) else { return nil }
        var r = CGRect.null
        for s in p.strokes where sel.strokeIDs.contains(s.id) { r = r.union(s.bounds) }
        for e in p.elements where sel.elementIDs.contains(e.id) { r = r.union(e.visualBounds) }
        return r.isNull ? nil : r
    }

    public func deleteSelection() {
        guard let sel = selection else { return }
        mutatePage(sel.pageID) { p in
            p.strokes.removeAll { sel.strokeIDs.contains($0.id) }
            p.elements.removeAll { sel.elementIDs.contains($0.id) }
        }
        selection = nil
    }

    public func translateSelection(by d: CGSize) {
        guard let sel = selection else { return }
        var newIDs = Set<UUID>()
        mutatePage(sel.pageID) { p in
            for k in p.strokes.indices where sel.strokeIDs.contains(p.strokes[k].id) {
                let t = p.strokes[k].translated(by: d)
                p.strokes[k] = t
                newIDs.insert(t.id)
            }
            for k in p.elements.indices where sel.elementIDs.contains(p.elements[k].id) {
                p.elements[k].frame = p.elements[k].frame.offsetBy(dx: d.width, dy: d.height)
            }
        }
        selection = InkSelection(pageID: sel.pageID, strokeIDs: newIDs, elementIDs: sel.elementIDs)
    }

    /// Phóng cả vùng chọn quanh `s.anchor` trong đúng một bước hoàn tác; chọn lại nét mới.
    public func scaleSelection(_ s: SelectionScale) {
        guard let sel = selection, abs(s.factor - 1) >= 0.001 else { return }
        var newIDs = Set<UUID>()
        mutatePage(sel.pageID) { p in
            for k in p.strokes.indices where sel.strokeIDs.contains(p.strokes[k].id) {
                let t = p.strokes[k].scaled(by: s.factor, about: s.anchor)
                p.strokes[k] = t
                newIDs.insert(t.id)
            }
            for k in p.elements.indices where sel.elementIDs.contains(p.elements[k].id) {
                p.elements[k] = p.elements[k].scaled(by: s.factor, about: s.anchor)
            }
        }
        selection = InkSelection(pageID: sel.pageID, strokeIDs: newIDs, elementIDs: sel.elementIDs)
    }

    public func recolorSelection(_ c: RGBA) {
        guard let sel = selection else { return }
        mutatePage(sel.pageID) { p in
            for k in p.strokes.indices where sel.strokeIDs.contains(p.strokes[k].id) {
                p.strokes[k].color = c
            }
            for k in p.elements.indices where sel.elementIDs.contains(p.elements[k].id) {
                if case .text(let tc) = p.elements[k].content {
                    p.elements[k].content = .text(tc.applying(.color(c), to: nil))
                }
            }
        }
    }

    // MARK: - Text style

    private func refreshSelectionHasText() {
        let has = !selectedTextElements().isEmpty
        if selectionHasText != has { selectionHasText = has }
    }

    public func selectedTextElements() -> [(pageID: UUID, element: PageElement)] {
        guard let sel = selection, let p = page(sel.pageID) else { return [] }
        return p.elements.compactMap { e in
            if sel.elementIDs.contains(e.id), case .text = e.content { return (sel.pageID, e) }
            return nil
        }
    }

    /// Định tuyến lệnh kiểu: host đang soạn → hộp chữ đang chọn (có hoàn tác) → kiểu mặc định.
    public func applyTextStyle(_ change: TextStyleChange) {
        for h in hosts.values { if h.host?.applyTextStyle(change) == true {
            // Host đã đẩy kiểu trộn mới vào `textStyle` (flush) → ghi nhớ thuộc tính vừa đổi làm mặc định.
            rememberTextDefault(change, from: textStyle.current, align: textStyle.align)
            refreshTextStyleState(); return
        } }
        let targets = selectedTextElements()
        if let pid = targets.first?.pageID {
            let ids = Set(targets.map(\.element.id))
            mutatePage(pid) { p in
                let ks = p.elements.indices.filter { k in
                    guard ids.contains(p.elements[k].id), case .text = p.elements[k].content else { return false }
                    return true
                }
                let boxes: [TextContent] = ks.compactMap { if case .text(let tc) = p.elements[$0].content { return tc }; return nil }
                // Bật/tắt quyết định một lần cho cả nhóm hộp (không đổi chỗ kiểu giữa các hộp).
                for (k, n) in zip(ks, TextContent.applying(change, toAll: boxes)) {
                    p.elements[k].content = .text(n)
                    p.elements[k].frame = n.fittedFrame(p.elements[k].frame)
                }
            }
            if let tc = selectedTextElements().compactMap({ e -> TextContent? in
                if case .text(let tc) = e.element.content { return tc }; return nil
            }).first {
                rememberTextDefault(change, from: tc.styles(in: nil), align: tc.align)
            }
        } else {
            textDefaults = textDefaults.applying(change, to: nil)
        }
        refreshTextStyleState()
    }

    /// Kiểu người dùng chọn gần nhất thành kiểu mặc định của hộp chữ mới. Quy tắc: chỉ lệnh kiểu tường minh mới gọi
    /// hàm này (chọn/bấm vào hộp có sẵn chỉ ĐỌC kiểu, không ghi đè); lệnh áp cho một đoạn bôi đen hay chỉ con trỏ
    /// cũng cập nhật mặc định, và chỉ thuộc tính vừa đổi được chép (kết quả sau khi áp, nên bật/tắt B/I/U và tô nền
    /// khớp đúng thứ người dùng thấy). Giá trị trộn (nil / .mixed) không xác định → giữ mặc định cũ.
    private func rememberTextDefault(_ change: TextStyleChange, from m: MixedTextStyle, align: TextAlign) {
        switch change {
        case .fontSize, .fontSizeStep: if let v = m.fontSize { textDefaults.fontSize = v }
        case .bold: textDefaults.bold = m.bold
        case .italic: textDefaults.italic = m.italic
        case .underline: textDefaults.underline = m.underline
        case .color: if let c = m.color { textDefaults.color = c }
        case .highlight:
            switch m.highlight {
            case .off: textDefaults.highlight = nil
            case .uniform(let c): textDefaults.highlight = c
            case .mixed: break
            }
        case .align: textDefaults.align = align
        }
    }

    /// Cập nhật `textStyle` từ hộp đang chọn hoặc mặc định (khi đang soạn thì host tự đẩy trạng thái).
    public func refreshTextStyleState() {
        refreshSelectionHasText()
        if textStyle.isEditing { return }
        let els = selectedTextElements().compactMap { e -> TextContent? in
            if case .text(let tc) = e.element.content { return tc }
            return nil
        }
        guard let first = els.first else {
            let m = textDefaults.styles(in: nil)
            textStyle.setIfChanged(current: m, align: textDefaults.align)
            return
        }
        var m = first.styles(in: nil)
        for tc in els.dropFirst() {
            let o = tc.styles(in: nil)
            if o.fontSize != m.fontSize { m.fontSize = nil }
            if o.color != m.color { m.color = nil }
            if o.highlight != m.highlight { m.highlight = .mixed }
            m.bold = m.bold && o.bold; m.italic = m.italic && o.italic; m.underline = m.underline && o.underline
        }
        textStyle.setIfChanged(current: m, align: first.align)
    }

    public func duplicateSelection() {
        guard let sel = selection, let p = page(sel.pageID) else { return }
        let d = CGSize(width: 16, height: 16)
        let newStrokes = p.strokes.filter { sel.strokeIDs.contains($0.id) }.map { $0.translated(by: d) }
        let newEls: [PageElement] = p.elements.filter { sel.elementIDs.contains($0.id) }.map { el in
            var e = el
            e.id = UUID()
            e.frame = e.frame.offsetBy(dx: d.width, dy: d.height)
            return e
        }
        guard !newStrokes.isEmpty || !newEls.isEmpty else { return }
        mutatePage(sel.pageID) { page in
            page.strokes.append(contentsOf: newStrokes)
            page.elements.append(contentsOf: newEls)
        }
        selection = InkSelection(pageID: sel.pageID,
                                 strokeIDs: Set(newStrokes.map(\.id)),
                                 elementIDs: Set(newEls.map(\.id)))
    }

    public func setElementFrame(_ elementID: UUID, on pageID: UUID, frame: CGRect) {
        mutatePage(pageID) { p in
            if let k = p.elements.firstIndex(where: { $0.id == elementID }) { p.elements[k].frame = frame }
        }
    }

    // MARK: - Text

    public func commitText(on pageID: UUID, id elementID: UUID, content: TextContent, frame: CGRect) {
        guard let p = page(pageID) else { return }
        let existing = p.elements.first { $0.id == elementID }
        let isEmpty = content.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isEmpty {
            if existing != nil {
                mutatePage(pageID) { page in page.elements.removeAll { $0.id == elementID } }
            }
            return
        }
        let frame = content.fittedFrame(frame)
        if let existing, case .text(let old) = existing.content, old.normalized() == content.normalized(), existing.frame == frame { return }
        mutatePage(pageID) { page in
            let el = PageElement(id: elementID, frame: frame, content: .text(content))
            if let k = page.elements.firstIndex(where: { $0.id == elementID }) {
                page.elements[k] = el
            } else {
                page.elements.append(el)
            }
        }
    }

    // MARK: - Pages

    private func template(basedOn page: Page?) -> Page {
        if let page, case .paper(let style) = page.background {
            return Page(size: page.size, background: .paper(style), paperColor: page.paperColor)
        }
        return Page(size: PageSizePreset.a4Portrait.size, background: .paper(.lined))
    }

    public func addPage(after index: Int? = nil, style: PaperStyle? = nil) {
        let idx = index ?? currentPageIndex
        var p = template(basedOn: notebook.pages.indices.contains(idx) ? notebook.pages[idx] : nil)
        if let style { p.background = .paper(style) }
        let insertAt = min(idx + 1, notebook.pages.count)
        mutatePages { $0.insert(p, at: insertAt) }
        goToPage(insertAt)
    }

    public func duplicatePage(at idx: Int) {
        guard notebook.pages.indices.contains(idx) else { return }
        var p = notebook.pages[idx]
        p.id = UUID()
        mutatePages { $0.insert(p, at: idx + 1) }
        goToPage(idx + 1)
    }

    public func deletePage(at idx: Int) {
        guard notebook.pages.indices.contains(idx) else { return }
        guard notebook.pages.count > 1 else {
            errorMessage = "Sổ tay cần ít nhất một trang."
            return
        }
        mutatePages { $0.remove(at: idx) }
    }

    public func movePage(from idx: Int, by delta: Int) {
        let target = idx + delta
        guard notebook.pages.indices.contains(idx), notebook.pages.indices.contains(target) else { return }
        mutatePages { $0.swapAt(idx, target) }
        goToPage(target)
    }

    public func setPaper(_ style: PaperStyle, at idx: Int) {
        guard notebook.pages.indices.contains(idx) else { return }
        mutatePage(notebook.pages[idx].id) { $0.background = .paper(style) }
    }

    public func goToPage(_ idx: Int) {
        guard notebook.pages.indices.contains(idx) else { return }
        endAllTextEditing()
        currentPageIndex = idx
        Task { @MainActor [weak self] in self?.commands.send(.scrollToPage(idx)) }
    }

    // MARK: - Import / insert

    /// Nhập các file thành trang mới sau trang `idx`. Việc đọc/dàn trang chạy nền; `busyMessage` được đặt trong lúc chạy.
    public func insertDocuments(_ urls: [URL], after idx: Int) async {
        guard !isClosed else { return }
        beginBusy("Đang nhập tài liệu…")
        defer { endBusy() }
        // Neo theo id trang: trong lúc chờ, trang có thể được thêm/xoá/đổi chỗ.
        let anchorID = notebook.pages.indices.contains(idx) ? notebook.pages[idx].id : nil
        var newPages: [Page] = []
        var failures: [String] = []
        for url in urls {
            do {
                newPages += try await DocumentImporter.makePages(from: url, assets: assets)
            } catch {
                failures.append("• \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        guard !isClosed else {   // editor đã đóng trong lúc nhập: không sửa/lưu sổ này nữa, dọn tệp vừa chép vào assets/
            for name in Self.backgroundAssets(of: newPages) { assets.remove(name) }
            return
        }
        if !failures.isEmpty { errorMessage = "Không nhập được:\n" + failures.joined(separator: "\n") }
        guard !newPages.isEmpty else { return }
        let at = anchorID.flatMap(pageIndex).map { $0 + 1 } ?? notebook.pages.count
        mutatePages { $0.insert(contentsOf: newPages, at: at) }
        goToPage(at)
    }

    /// Tên asset được dùng làm nền (PDF/ảnh) của các trang.
    nonisolated static func backgroundAssets(of pages: [Page]) -> Set<String> {
        var names = Set<String>()
        for pg in pages {
            switch pg.background {
            case .pdf(let a, _), .image(let a): names.insert(a)
            case .paper: break
            }
        }
        return names
    }

    public func addImageElement(from url: URL, to pageID: UUID, at point: CGPoint?) {
        guard let img = NSImage(contentsOf: url), let name = try? assets.importFile(url) else {
            errorMessage = "Không đọc được ảnh \(url.lastPathComponent)."
            return
        }
        addImageElement(named: name, size: img.size, to: pageID, at: point)
    }

    @discardableResult
    public func addImage(_ img: NSImage, to pageID: UUID, at point: CGPoint?) -> Bool {
        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]),
              let name = try? assets.add(data: png, ext: "png")
        else {
            errorMessage = "Không đọc được ảnh."
            return false
        }
        addImageElement(named: name, size: img.size, to: pageID, at: point)
        return true
    }

    public func addImageElement(named name: String, size: CGSize, to pageID: UUID, at point: CGPoint?) {
        guard let p = page(pageID) else { return }
        let board = notebook.isWhiteboard
        // Bảng trắng không có khung trang: giới hạn kích thước cố định, không kẹp vào trang danh nghĩa.
        let maxW = board ? 800 : p.size.width * 0.6, maxH = board ? 800 : p.size.height * 0.5
        let s = min(1, maxW / max(size.width, 1), maxH / max(size.height, 1))
        let sz = CGSize(width: size.width * s, height: size.height * s)
        let c = point ?? (board ? viewportCenter : nil) ?? CGPoint(x: p.size.width / 2, y: p.size.height / 2)
        var f = CGRect(x: c.x - sz.width / 2, y: c.y - sz.height / 2, width: sz.width, height: sz.height)
        if !board {
            f.origin.x = min(max(0, f.origin.x), max(0, p.size.width - f.width))
            f.origin.y = min(max(0, f.origin.y), max(0, p.size.height - f.height))
        }
        let el = PageElement(frame: f, content: .image(asset: name))
        mutatePage(pageID) { $0.elements.append(el) }
        tool = .lasso
        selection = InkSelection(pageID: pageID, strokeIDs: [], elementIDs: [el.id])
    }

    public func handleDrop(_ urls: [URL], on pageID: UUID, at point: CGPoint?) {
        var docs: [URL] = []
        for url in urls {
            if let t = UTType(filenameExtension: url.pathExtension.lowercased()), t.conforms(to: .image) {
                addImageElement(from: url, to: pageID, at: point)
            } else {
                docs.append(url)
            }
        }
        guard !docs.isEmpty else { return }
        if notebook.isWhiteboard || documentsAsImages {
            let at = point ?? viewportCenter ?? .zero
            Task { await insertDocumentsAsImages(docs, on: pageID, at: at) }
        } else if let idx = pageIndex(pageID) {
            Task { await insertDocuments(docs, after: idx) }
        }
    }

    // MARK: - Clipboard

    public var canCopySelection: Bool {
        guard let sel = selection, let p = page(sel.pageID) else { return false }
        return p.strokes.contains { sel.strokeIDs.contains($0.id) } || p.elements.contains { sel.elementIDs.contains($0.id) }
    }

    @discardableResult
    public func copySelection() -> Bool { copySelectionPayload() != nil }

    /// Ghi clipboard và trả payload đã ghi (chỉ gồm các mục thực sự được chép).
    private func copySelectionPayload() -> InkClipboard.Payload? {
        guard let sel = selection, let p = page(sel.pageID) else { return nil }
        let strokes = p.strokes.filter { sel.strokeIDs.contains($0.id) }
        var elements: [PageElement] = []
        var images: [String: Data] = [:]
        for e in p.elements where sel.elementIDs.contains(e.id) {
            if case .image(let name) = e.content {
                guard let data = try? Data(contentsOf: assets.url(for: name)) else { continue }
                images[name] = data
            }
            elements.append(e)
        }
        guard !strokes.isEmpty || !elements.isEmpty else { return nil }
        var bounds = CGRect.null
        for s in strokes { bounds = bounds.union(s.bounds) }
        for e in elements { bounds = bounds.union(e.frame) }
        let payload = InkClipboard.Payload(sourceNotebook: notebook.id, sourcePage: sel.pageID, bounds: bounds,
                                           strokes: strokes, elements: elements, images: images)
        guard InkClipboard.write(payload, png: InkClipboard.png(of: payload, assets: assets), to: pasteboard) else { return nil }
        pasteChain = nil
        return payload
    }

    /// Cắt: chỉ xoá các mục đã vào clipboard (mục không đọc được vẫn ở lại trang), một bước undo.
    @discardableResult
    public func cutSelection() -> Bool {
        guard let payload = copySelectionPayload(), let sel = selection else { return false }
        let strokeIDs = Set(payload.strokes.map(\.id)), elementIDs = Set(payload.elements.map(\.id))
        mutatePage(sel.pageID) { p in
            p.strokes.removeAll { strokeIDs.contains($0.id) }
            p.elements.removeAll { elementIDs.contains($0.id) }
        }
        selection = nil
        return true
    }

    public var pasteboardHasPastable: Bool {
        let pb = pasteboard
        guard let types = pb.types else { return false }
        if types.contains(InkClipboard.type) || types.contains(.string) { return true }
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) { return true }
        return pb.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    private func pasteInkPayload(_ payload: InkClipboard.Payload, onto pid: UUID, page p: Page, at point: CGPoint?) -> Bool {
        var rename: [String: String] = [:]
        var imported: [String] = []
        for (name, data) in payload.images {
            let ext = (name as NSString).pathExtension
            guard let new = try? assets.add(data: data, ext: ext.isEmpty ? "png" : ext) else {
                for n in imported { assets.remove(n) }
                errorMessage = "Không dán được ảnh."
                return false
            }
            rename[name] = new
            imported.append(new)
        }
        let board = notebook.isWhiteboard
        let chainCount = (pasteChain?.changeCount == pasteboard.changeCount && pasteChain?.pageID == pid) ? pasteChain!.count : 0
        let isSource = pid == payload.sourcePage
        let samePage = isSource || chainCount > 0
        let repeatCount = board ? chainCount : chainCount + (isSource ? 1 : 0)
        let d = InkClipboard.placement(bounds: payload.bounds, targetPageSize: board ? nil : p.size,
                                       viewportCenter: point ?? viewportCenter, samePage: samePage,
                                       repeatCount: repeatCount)
        let strokes = payload.strokes.map { $0.translated(by: d) }
        var elements: [PageElement] = []
        for var e in payload.elements {
            if case .image(let name) = e.content {
                guard let new = rename[name] else { continue }
                e.content = .image(asset: new)
            }
            e.id = UUID()
            e.frame = e.frame.offsetBy(dx: d.width, dy: d.height)
            elements.append(e)
        }
        guard !strokes.isEmpty || !elements.isEmpty else {
            for n in imported { assets.remove(n) }
            return false
        }
        mutatePage(pid) { page in
            page.strokes.append(contentsOf: strokes)
            page.elements.append(contentsOf: elements)
        }
        pasteChain = (pasteboard.changeCount, pid, chainCount + 1)
        tool = .lasso
        selection = InkSelection(pageID: pid, strokeIDs: Set(strokes.map(\.id)), elementIDs: Set(elements.map(\.id)))
        return true
    }

    /// Dán từ clipboard: vùng chọn InkNote → file (như kéo thả) → chữ → ảnh. Chữ thắng ảnh vì nhiều app
    /// (Pages, Keynote, Preview...) ghi kèm PDF/TIFF cho đoạn chữ được chép.
    @discardableResult
    public func pasteFromClipboard(onto pageID: UUID?, at point: CGPoint? = nil) -> Bool {
        guard let pid = pageID ?? currentPage?.id, let p = page(pid) else { return false }
        let pb = pasteboard
        if let payload = InkClipboard.read(from: pb) { return pasteInkPayload(payload, onto: pid, page: p, at: point) }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            handleDrop(urls, on: pid, at: point)
            return true
        }
        if let s = pb.string(forType: .string), !s.isEmpty {
            // "Copy Image" của trình duyệt ghi kèm URL ảnh dạng chữ: chuỗi chỉ là một URL mà có ảnh đọc được thì dán ảnh.
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            let loneURL = !trimmed.contains(where: \.isWhitespace)
                && URL(string: trimmed)?.scheme.map { ["http", "https", "file"].contains($0.lowercased()) } == true
            if loneURL, pb.canReadObject(forClasses: [NSImage.self], options: nil), let img = NSImage(pasteboard: pb) {
                return addImage(img, to: pid, at: point)
            }
            var tc = textDefaults; tc.string = s; tc = tc.normalized()
            let frame: CGRect
            if notebook.isWhiteboard {
                let w: CGFloat = 480, h = TextMetrics.contentHeight(tc, width: w)
                let c = point ?? viewportCenter ?? .zero
                frame = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
            } else {
                let w = p.size.width - 120
                frame = CGRect(x: 60, y: 80, width: w, height: TextMetrics.contentHeight(tc, width: w))
            }
            let el = PageElement(frame: frame, content: .text(tc))
            mutatePage(pid) { $0.elements.append(el) }
            tool = .lasso
            selection = InkSelection(pageID: pid, strokeIDs: [], elementIDs: [el.id])
            return true
        }
        if let img = NSImage(pasteboard: pb) { return addImage(img, to: pid, at: point) }
        return false
    }

    /// Bảng trắng: tài liệu thả vào thành các phần tử ảnh (mỗi trang render 2x, tối đa 10 trang/tài liệu).
    public func insertDocumentsAsImages(_ urls: [URL], on pageID: UUID, at point: CGPoint) async {
        guard !isClosed else { return }
        beginBusy("Đang nhập tài liệu…")
        defer { endBusy() }
        let assets = self.assets
        var elements: [PageElement] = []
        var failures: [String] = []
        var y = point.y
        for url in urls {
            do {
                let pages = Array(try await DocumentImporter.makePages(from: url, assets: assets).prefix(10))
                // Render từng trang thành PNG 2x ngoài main thread; tài liệu trung gian (PDF) bị xoá sau đó.
                let rendered: [(name: String, size: CGSize)] = try await Task.detached(priority: .userInitiated) {
                    var out: [(name: String, size: CGSize)] = []
                    let sources = Self.backgroundAssets(of: pages)
                    do {
                        for pg in pages {
                            guard let img = PageRenderer.renderImage(pg, assets: assets, scale: 2),
                                  let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
                            else { throw ImportError.unreadable }
                            out.append((try assets.add(data: png, ext: "png"), pg.size))
                        }
                    } catch {
                        // Lỗi giữa chừng: không để lại PNG đã ghi lẫn tài liệu nguồn trong assets/.
                        for r in out { assets.remove(r.name) }
                        for a in sources { assets.remove(a) }
                        throw error
                    }
                    for a in sources { assets.remove(a) }
                    return out
                }.value
                for r in rendered {
                    elements.append(PageElement(frame: CGRect(x: point.x, y: y, width: r.size.width, height: r.size.height),
                                                content: .image(asset: r.name)))
                    y += r.size.height + 24
                }
            } catch {
                failures.append("• \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        guard !isClosed else {
            for e in elements { if case .image(let name) = e.content { assets.remove(name) } }
            return
        }
        if !failures.isEmpty { errorMessage = "Không nhập được:\n" + failures.joined(separator: "\n") }
        guard !elements.isEmpty, page(pageID) != nil else { return }
        mutatePage(pageID) { $0.elements.append(contentsOf: elements) }
    }

    // MARK: - Export

    /// Xuất cả sổ thành PDF. Render từ snapshot trên luồng nền; `busyMessage` được đặt trong lúc chạy.
    public func exportPDF(to url: URL) async throws {
        guard !isClosed else { return }
        endAllTextEditing()
        beginBusy("Đang xuất PDF…")
        defer { endBusy() }
        let pages = notebook.pages
        let assets = self.assets
        let board = notebook.isWhiteboard
        try await Task.detached(priority: .userInitiated) {
            if board, let page = pages.first {
                try PageRenderer.exportBoardPDF(page, assets: assets, to: url)
            } else {
                try PageRenderer.exportPDF(pages: pages, assets: assets, to: url)
            }
        }.value
    }

    /// PNG của một trang (đồng bộ, dùng cho trang nhỏ/test; UI dùng `exportPNG` chạy nền).
    public func pagePNGData(at index: Int, scale: CGFloat = 3) -> Data? {
        if !isClosed { endAllTextEditing() }
        guard notebook.pages.indices.contains(index) else { return nil }
        return PageRenderer.pngExport(page: notebook.pages[index], isBoard: notebook.isWhiteboard,
                                      assets: assets, scale: scale)?.data
    }

    /// Xuất PNG một trang ra `url`: snapshot trang rồi render/mã hoá/ghi (nguyên tử) trên luồng nền,
    /// `busyMessage` được đặt trong lúc chạy. Vượt giới hạn kích thước → tự hạ độ phân giải (`scaledDown`).
    @discardableResult
    public func exportPNG(at index: Int, to url: URL, scale: CGFloat = 3) async throws -> PageRenderer.PNGExport {
        guard !isClosed, notebook.pages.indices.contains(index) else { throw ExportError.pageUnavailable }
        endAllTextEditing()
        beginBusy("Đang xuất PNG…")
        defer { endBusy() }
        let page = notebook.pages[index]
        let board = notebook.isWhiteboard
        let assets = self.assets
        return try await Task.detached(priority: .userInitiated) {
            guard let out = PageRenderer.pngExport(page: page, isBoard: board, assets: assets, scale: scale)
            else { throw ExportError.renderFailed }
            try out.data.write(to: url, options: .atomic)
            return out
        }.value
    }

    public enum ExportError: LocalizedError {
        case pageUnavailable, renderFailed
        public var errorDescription: String? {
            switch self {
            case .pageUnavailable: return "Không có trang để xuất."
            case .renderFailed: return "Không render được trang."
            }
        }
    }

    // MARK: - Saving

    private func beginBusy(_ message: String) {
        busyCount += 1
        busyMessage = message
    }

    private func endBusy() {
        busyCount = max(0, busyCount - 1)
        if busyCount == 0 { busyMessage = nil }
    }

    private func markDirty() {
        isDirty = true
        dirtyGeneration &+= 1
        saveStatus.set(.unsaved)
    }

    /// Ghi nhớ camera mới; không đánh dấu sổ dirty, không đổi `modified`. Ghi `camera.json` sau một nhịp debounce.
    public func setBoardCamera(_ camera: Camera) {
        guard !isClosed else { return }
        let c = camera.sanitized
        guard c != boardCamera else { return }
        boardCamera = c
        cameraDirty = true
        cameraTask?.cancel()
        let delay = cameraSaveDelay
        cameraTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            self?.flushBoardCamera()
        }
    }

    /// Ghi nhớ vị trí nhìn của sổ tay; không đánh dấu sổ dirty. Gọi được ở mỗi sự kiện cuộn: chỉ so sánh rồi hẹn
    /// một lần ghi `view.json` (không huỷ hẹn cũ → cuộn liên tục vẫn ghi đều mỗi `cameraSaveDelay`).
    public func setViewPosition(_ position: NotebookViewPosition) {
        guard !isClosed, let p = position.sanitized, p != viewPosition else { return }
        viewPosition = p
        viewPositionDirty = true
        guard viewPositionTask == nil else { return }
        let delay = cameraSaveDelay
        viewPositionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            self?.viewPositionTask = nil
            self?.flushViewPosition()
        }
    }

    /// Ghi `view.json` nếu có thay đổi chưa ghi (nguyên tử, trên hàng đợi I/O của sổ).
    public func flushViewPosition(sync: Bool = false) {
        viewPositionTask?.cancel()
        viewPositionTask = nil
        guard viewPositionDirty, let pos = viewPosition else {
            if sync { ioQueue.sync {} }
            return
        }
        viewPositionDirty = false
        let dir = folder
        let work: @Sendable () -> Void = {
            do { try ViewPositionFile.write(pos, to: dir) } catch { NSLog("InkNote: view position save failed: \(error)") }
        }
        if sync { ioQueue.sync(execute: work) } else { ioQueue.async(execute: work) }
    }

    /// Ghi `camera.json` nếu có thay đổi chưa ghi (nguyên tử, trên hàng đợi I/O của sổ).
    public func flushBoardCamera(sync: Bool = false) {
        cameraTask?.cancel()
        cameraTask = nil
        guard cameraDirty, let cam = boardCamera else {
            if sync { ioQueue.sync {} }
            return
        }
        cameraDirty = false
        let dir = folder
        let work: @Sendable () -> Void = {
            do { try CameraFile.write(cam, to: dir) } catch { NSLog("InkNote: camera save failed: \(error)") }
        }
        if sync { ioQueue.sync(execute: work) } else { ioQueue.async(execute: work) }
    }

    /// Chốt mọi thứ đang dở mà không đóng editor: kết thúc nhập chữ, ghi camera.json và lưu sổ (đồng bộ).
    /// Gọi trước khi cửa sổ đóng/thu hồi view canvas (khi các host còn sống). Trả về `false` nếu lưu lỗi.
    @discardableResult
    public func flushAll() -> Bool {
        guard !isClosed else { return !isDirty }
        endAllTextEditing()
        flushBoardCamera(sync: true)
        flushViewPosition(sync: true)
        saveNow(sync: true)
        if isDirty { NSLog("InkNote: sổ \(id) chưa lưu được (còn thay đổi chưa ghi).") }
        return !isDirty
    }

    /// Đóng editor: chốt mọi thứ như `flushAll` rồi không nhận thay đổi/nhập-xuất nào nữa. Trả về `false` nếu lần ghi lỗi
    /// (sổ vẫn dirty; người gọi nên báo lỗi cho người dùng).
    @discardableResult
    public func close() -> Bool {
        guard !isClosed else { return !isDirty }
        let ok = flushAll()
        isClosed = true
        assets.trimPDFs()   // các bản PDF mở thêm khi cuộn: không giữ sau khi đóng sổ
        return ok
    }

    /// `flushAll()`; chỉ khi thành công mới `close()`. Ghi lỗi thì editor vẫn mở (`isClosed == false`).
    @discardableResult
    public func closeIfSaved() -> Bool {
        guard flushAll() else { return false }
        close()
        return true
    }

    /// Chạy `body` trên hàng đợi I/O của sổ này, sau mọi lần ghi đang chạy (dùng để chép thư mục không dính ghi dở).
    func runOnIOQueue<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        let q = ioQueue
        return try await withCheckedThrowingContinuation { cont in
            q.async { cont.resume(with: Result { try body() }) }
        }
    }

    /// Đánh dấu có thay đổi và lên lịch lưu sau 1,2 giây (gộp nhiều thay đổi).
    public func scheduleSave() {
        guard !isClosed else { return }
        markDirty()
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Chụp snapshot rồi dựng thumbnail + ghi đĩa trên hàng đợi I/O (không chặn main). Sổ được ghi qua
    /// `journalWriter`: thường chỉ nối một bản ghi nhỏ vào `journal.bin`, đôi khi ghi lại cả `notebook.json` (nén).
    /// `isDirty` chỉ được xoá khi ghi thành công; ghi lỗi thì vẫn dirty để lần lưu/đóng sau thử lại.
    /// `sync: true` luôn chờ mọi lần ghi đang chạy trên hàng đợi (kể cả khi không còn dirty) — dùng khi đóng/thoát.
    public func saveNow(sync: Bool = false) {
        saveTask?.cancel()
        saveTask = nil
        guard isDirty else {
            if sync { ioQueue.sync {} }
            return
        }
        notebook.modified = Date()
        let nb = notebook
        let assets = self.assets
        let generation = dirtyGeneration
        let hook = beforeWriteHook
        let writer = journalWriter
        saveStatus.set(.saving)
        let work: @Sendable () -> Bool = {
            hook?()
            do {
                let thumb = PageRenderer.thumbnailPNG(for: nb, assets: assets, width: 320)
                _ = try writer.save(nb, thumbnail: thumb)
                return true
            } catch {
                NSLog("InkNote: save failed: \(error)")
                return false
            }
        }
        if sync {
            if ioQueue.sync(execute: work) { didSave(generation) } else { didFail(generation) }
        } else {
            ioQueue.async { [weak self] in
                let ok = work()
                Task { @MainActor in
                    if ok { self?.didSave(generation) } else { self?.didFail(generation) }
                }
            }
        }
    }

    private func didSave(_ generation: Int) {
        if generation == dirtyGeneration {
            // Một lần ghi hoàn tất chỉ phát một lần: lần hoàn tất async muộn sau flush đồng bộ hoặc sau close thì bỏ qua.
            let wasDirty = isDirty
            isDirty = false
            saveStatus.set(.saved)
            if wasDirty && !isClosed { didSave.send() }
        }
        // Thế hệ cũ hơn: markDirty đã đặt .unsaved (hoặc lần ghi mới hơn đang .saving) → giữ nguyên.
    }

    private func didFail(_ generation: Int) {
        // Thay đổi mới hơn đã lên lịch lưu lại → giữ nguyên; nếu không thì báo lỗi (vẫn dirty).
        if generation == dirtyGeneration { saveStatus.set(.failed) }
    }
}
