import AppKit
import Combine
import InkNoteCore
import SwiftUI

/// Đích của menu lệnh: phát (`objectWillChange`) khi danh sách cửa sổ, cửa sổ đang ở trước, tab đang chọn của nó, trạng
/// thái của tab đó hay tác vụ thư viện đổi. `InkNoteCommands` quan sát đối tượng này chứ không quan sát `WindowManager`,
/// để đổi cửa sổ trước chỉ làm mới menu, không chạy lại view của mọi tab.
@MainActor
final class MenuTarget: ObservableObject {}

/// Bộ quản lý cửa sổ: danh sách cửa sổ, cửa sổ đang ở trước và tab đang chọn của nó (menu lệnh nhắm vào đó, qua `menu`),
/// thư viện + bảng sổ đang mở dùng chung, trạng thái bận của thư viện (thay đổi duy nhất mà `objectWillChange` phát).
@MainActor
final class WindowManager: ObservableObject {
    /// `static let` khởi tạo lười; thư viện (`library`) còn được nạp lười hơn nữa, ở lần truy cập đầu.
    static let shared = WindowManager()

    struct LibraryBusy: Equatable {
        let message: String
        let tab: UUID
        /// Sổ mà tác vụ đang ghi lại (đổi tên): không mở sổ đó cho tới khi xong, kẻo editor đọc tên cũ rồi ghi đè.
        var notebook: UUID? = nil
    }

    /// Thư viện, nạp ở lần truy cập đầu (cửa sổ đầu tiên, Cài đặt khi cần chuyển, hay probe); lớp vẽ màn hình và
    /// Cài đặt chỉ cần `libraryRoot`. Nạp xong thì bắt đầu lịch tự xoá thùng rác. Đã nạp thì giữ suốt đời app.
    var library: LibraryStore {
        if let loadedLibrary { return loadedLibrary }
        let root = libraryRoot
        #if DEBUG
        // SNAP (bộ chụp ảnh thật sự sẽ chạy trên thư viện không phải thư viện thật): xoá vĩnh viễn thì xoá hẳn,
        // không đẩy vào Thùng rác macOS. Mọi trường hợp khác (kể cả SNAP bị từ chối) vẫn dùng Thùng rác macOS.
        let library = LibraryStore(root: root, moveToTrash: !SnapshotDriver.willRun(libraryRoot: root))
        #else
        let library = LibraryStore(root: root)
        #endif
        loadedLibrary = library
        startTrashPurgeSchedule()   // trước khi dựng thư viện: lần vẽ đầu không còn mục quá hạn
        return library
    }
    var isLibraryLoaded: Bool { loadedLibrary != nil }
    private(set) var loadedLibrary: LibraryStore?
    /// Nơi đặt thư viện (biến môi trường > thư mục đã lưu > Application Support), tính một lần và cập nhật khi đổi
    /// thư mục (xem `WindowManager+LibraryFolder`).
    var cachedLocation: LibraryLocation.Resolution?
    /// Đang đổi thư mục lưu sổ: không mở sổ nào, không bật lớp vẽ màn hình (kẻo ghi vào thư mục cũ giữa lúc chép).
    @Published var isChangingLibrary = false {
        willSet { menu.objectWillChange.send() }
    }
    #if DEBUG
    /// Probe: thay bộ chuyển thư viện (vd. một bộ chép luôn lỗi).
    var makeMover: () -> LibraryMover = { LibraryMover() }
    /// Probe: nội dung hộp thoại gần nhất của luồng đổi thư mục (tiêu đề, xuống dòng, nội dung).
    var lastAlertText: String?
    #endif
    let registry = OpenNotebookRegistry()
    /// Tab sổ đã đóng gần đây (Tìm tab), lưu cạnh thư viện: `library.root/recently-closed.json`. Nạp ở lần truy cập đầu.
    var recentlyClosed: RecentlyClosedStore {
        if let loadedRecentlyClosed { return loadedRecentlyClosed }
        let store = RecentlyClosedStore(storage: FileRecentlyClosedStorage(
            url: libraryRoot.appendingPathComponent(Self.recentlyClosedFile)))
        loadedRecentlyClosed = store
        return store
    }
    private var loadedRecentlyClosed: RecentlyClosedStore?
    /// Kéo tab (một lúc chỉ một tab được kéo, trong mọi cửa sổ).
    let drag = TabDragController()
    /// Menu lệnh quan sát đối tượng này (xem `MenuTarget`).
    let menu = MenuTarget()
    private(set) var windows: [InkWindowController] = [] {
        willSet { menu.objectWillChange.send() }
    }
    /// Bỏ view của tab nền rảnh lâu, vượt giới hạn hoặc khi áp lực bộ nhớ (dựng ở cửa sổ đầu tiên).
    lazy var tabViews = TabViewKeeper(manager: self)
    private(set) var front: InkWindowController? {
        willSet { menu.objectWillChange.send() }
        didSet { if front !== oldValue { watchFront() } }
    }
    /// Tác vụ thư viện đang chạy (tạo, nhập, đổi tên, nhân bản…) và tab đã khởi động nó (chỉ tab đó hiện lớp phủ).
    @Published var libraryBusy: LibraryBusy? {
        willSet { menu.objectWillChange.send() }
    }

    private var frontWatch: Set<AnyCancellable> = []
    private var tabWatch: AnyCancellable?
    private var penDefaultWatch: AnyCancellable?
    /// Theo dõi `didSave` của từng sổ đang mở (theo id sổ) để làm mới thumbnail trong thư viện.
    private var saveWatch: [UUID: AnyCancellable] = [:]

    static let libraryBusyMessage = "Đang có tác vụ thư viện khác, đợi xong rồi thử lại."
    static let busyCloseMessage = "Đang nhập/xuất tài liệu, đợi xong rồi đóng."
    static let missingNotebookMessage = "Sổ này không còn trong thư viện."
    static let recentlyClosedFile = "recently-closed.json"

    private init() {
        // Đổi bút mặc định trong Cài đặt: đặt lại kho bút rồi nạp lại ô bút của mọi editor đang mở. `$` phát trước khi
        // giá trị đổi, nên dùng giá trị nhận được.
        penDefaultWatch = AppSettingsStore.shared.$defaultPen.dropFirst().sink { [weak self] pen in
            PenSettingsStore.shared.resetPens(to: pen)
            for window in self?.windows ?? [] {
                for tab in window.orderedTabs { tab.editor?.reloadPenSlot() }
            }
            ScreenOverlayController.shared.editor?.reloadPenSlot()
        }
    }

    var activeTab: TabModel? { front?.selectedTab }
    var activeEditor: NotebookEditor? { activeTab?.editor }

    /// Editor của sổ đang mở ở một tab nào đó (nil nếu sổ không mở).
    func editor(for notebook: UUID) -> NotebookEditor? {
        guard let owner = registry.owner(of: notebook) else { return nil }
        return controller(containing: owner)?.tabs[owner]?.editor
    }

    /// Thư viện đang bận → báo cho người dùng ở `tab` và trả `true`.
    func refuseIfLibraryBusy(_ tab: TabModel) -> Bool {
        guard libraryBusy != nil else { return false }
        tab.errorMessage = Self.libraryBusyMessage
        return true
    }

    // MARK: - Đã xoá gần đây

    /// Xoá sổ = chuyển vào "Đã xoá gần đây" (không hỏi). Từ chối khi thư viện bận hoặc sổ đang mở ở một tab; lỗi thì báo ở `tab`.
    @discardableResult
    func trash(_ notebook: UUID, from tab: TabModel, now: Date = Date()) -> Bool {
        guard !refuseIfLibraryBusy(tab) else { return false }
        guard registry.owner(of: notebook) == nil else {
            tab.errorMessage = CardMenuItems.openHint
            return false
        }
        let title = library.notebooks.first { $0.id == notebook }?.title ?? ""
        guard library.delete(notebook, now: now) else {
            tab.errorMessage = "Không xoá được “\(displayTitle(title))”."
            return false
        }
        recentlyClosed.remove(notebook: notebook)   // sổ đã vào thùng rác: không còn gì để "mở lại"
        return true
    }

    @discardableResult
    func restoreFromTrash(_ notebook: UUID, from tab: TabModel) -> Bool {
        guard !refuseIfLibraryBusy(tab) else { return false }
        let title = displayTitle(library.trashed.first { $0.id == notebook }?.meta.title ?? "")
        switch library.restore(notebook) {
        case .restored: return true
        case .alreadyInLibrary:
            tab.errorMessage = "Không khôi phục được “\(title)”: thư viện đã có một sổ cùng mã."
        case .failed:
            tab.errorMessage = "Không khôi phục được “\(title)”."
        }
        return false
    }

    @discardableResult
    func purgeFromTrash(_ notebook: UUID, from tab: TabModel) -> Bool {
        guard !refuseIfLibraryBusy(tab) else { return false }
        let title = displayTitle(library.trashed.first { $0.id == notebook }?.meta.title ?? "")
        guard library.purge(notebook) else {
            tab.errorMessage = "Không xoá vĩnh viễn được “\(title)”."
            return false
        }
        return true
    }

    func emptyTrash(from tab: TabModel) {
        guard !refuseIfLibraryBusy(tab) else { return }
        let total = library.trashed.count
        let failed = total - library.emptyTrash()
        if failed > 0 { tab.errorMessage = "Không dọn sạch được \(failed) mục." }
    }

    // MARK: - Tự xoá hẳn sau 30 ngày

    static let trashPurgeInterval: TimeInterval = 24 * 3600
    static let trashPurgeRetryDelay: TimeInterval = 60
    private var trashPurgeTimer: Timer?
    private var trashPurgeRetry: Timer?

    /// Thư viện bận → hẹn thử lại một lần sau `trashPurgeRetryDelay`, trả `false`. Ngược lại huỷ hẹn (nếu có), xoá hẳn sổ quá hạn
    /// rồi bỏ các sổ còn trong thùng rác khỏi "Tab đã đóng", trả `true`.
    @discardableResult
    func purgeExpiredTrash(now: Date = Date()) -> Bool {
        guard libraryBusy == nil else {
            trashPurgeRetry?.invalidate()
            let retry = Timer(timeInterval: Self.trashPurgeRetryDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.purgeExpiredTrash() }
            }
            RunLoop.main.add(retry, forMode: .common)
            trashPurgeRetry = retry
            return false
        }
        trashPurgeRetry?.invalidate()
        trashPurgeRetry = nil
        library.purgeExpired(now: now)
        recentlyClosed.remove(notebooks: Set(library.trashed.map(\.id)))
        return true
    }

    /// Xoá ngay lúc khởi động, rồi lặp mỗi `trashPurgeInterval` (chạy cả khi đang cuộn/kéo: mode `.common`).
    func startTrashPurgeSchedule() {
        purgeExpiredTrash()
        trashPurgeTimer?.invalidate()
        let timer = Timer(timeInterval: Self.trashPurgeInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.purgeExpiredTrash() }
        }
        RunLoop.main.add(timer, forMode: .common)
        trashPurgeTimer = timer
    }

    private func displayTitle(_ title: String) -> String { title.isEmpty ? TabModel.untitled : title }

    /// Sổ đang là đích của tác vụ thư viện (đổi tên) → báo ở `tab` và trả `true`.
    private func refuseIfBeingRewritten(_ notebook: UUID, _ tab: TabModel) -> Bool {
        guard libraryBusy?.notebook == notebook else { return false }
        tab.errorMessage = Self.libraryBusyMessage
        return true
    }

    /// Sổ đang được mở (đã giữ chỗ trong bảng sổ nhưng editor chưa xong): chưa được nhân bản.
    func isOpening(_ notebook: UUID) -> Bool {
        registry.owner(of: notebook) != nil && editor(for: notebook) == nil
    }

    /// Đóng cửa sổ / thoát app bị từ chối khi một tab trong `tabs` đang nhập/xuất (editor bận) hoặc đã khởi động tác vụ
    /// thư viện đang chạy (nhập tài liệu, nhân bản…); `quitting`: tác vụ thư viện nào đang chạy cũng từ chối, kể cả
    /// khi tab khởi động nó không còn. Từ chối → đưa tab đó lên, kêu bíp, báo "Đang nhập/xuất…", trả `true` (không
    /// lưu, không đóng gì).
    func refuseCloseIfBusy(_ tabs: [TabModel], quitting: Bool = false) -> Bool {
        let busy: TabModel?
        if let tab = tabs.first(where: \.isBusy) {
            busy = tab
        } else if let task = libraryBusy, let tab = tabs.first(where: { $0.id == task.tab }) {
            busy = tab
        } else if let task = libraryBusy, quitting {
            // Tab khởi động tác vụ không thuộc `tabs` hoặc đã đóng: báo ở tab sở hữu tác vụ, không còn thì ở tab đang
            // chọn của cửa sổ trước; không có tab nào vẫn từ chối (bíp).
            busy = controller(containing: task.tab)?.tabs[task.tab] ?? front?.selectedTab ?? windows.first?.selectedTab
        } else {
            return false
        }
        if let busy {
            reveal(tabID: busy.id)
            busy.errorMessage = Self.busyCloseMessage
        }
        NSSound.beep()
        return true
    }

    /// Các tab lưu lỗi khi đóng cửa sổ / thoát: chỉ tab đầu tiên giữ thông báo (có "Đóng không lưu") và được đưa lên
    /// trước; các tab lỗi khác bỏ thông báo (thử lại thì chúng lần lượt báo, không có thông báo cũ chờ sẵn).
    func presentCloseFailure(_ failed: [TabModel]) {
        guard let first = failed.first else { return }
        for tab in failed.dropFirst() { tab.closeFailure = nil }
        reveal(tabID: first.id)
    }

    // MARK: - Cửa sổ

    /// Cửa sổ mới: có cửa sổ nguồn (`cascadeFrom` hoặc cửa sổ trước) → khung của nó dời (+28, −28) và giữ trong vùng nhìn
    /// thấy của màn hình, không vừa thì đặt giữa; không có cửa sổ nào → 1200×780 ở giữa màn hình.
    /// `activate == false` (cửa sổ chạy theo con trỏ khi kéo tab ra): chỉ `orderFront`, không thành cửa sổ chính,
    /// `front` giữ nguyên; thanh tab được dựng và vẽ trước khi cửa sổ hiện, để khung hình đầu đã có tab.
    @discardableResult
    func newWindow(tabs: [TabModel] = [], frame: NSRect? = nil, cascadeFrom: InkWindowController? = nil,
                   activate: Bool = true) -> InkWindowController {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }   // đang chạy nền
        _ = library    // nạp thư viện (và bắt đầu lịch tự xoá thùng rác) trước khi dựng view
        _ = tabViews   // nguồn áp lực bộ nhớ chạy từ cửa sổ đầu tiên
        let source = frame == nil ? (cascadeFrom ?? front) : nil
        let c = InkWindowController(manager: self, tabs: tabs,
                                    frame: frame ?? source.map(Self.cascadedFrame(from:)) ?? Self.defaultFrame())
        windows.append(c)
        tabViews.scheduleEvaluation()   // cửa sổ mới thêm một tab đang chọn: giữ tổng số view trong giới hạn
        if activate {
            c.window.makeKeyAndOrderFront(nil)
            front = c
        } else {
            c.window.contentView?.layoutSubtreeIfNeeded()
            c.window.displayIfNeeded()
            c.window.orderFront(nil)
        }
        return c
    }

    private static func cascadedFrame(from source: InkWindowController) -> NSRect {
        let base = source.window.frame
        let visible = (source.window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var frame = base.offsetBy(dx: 28, dy: -28)
        if frame.maxX > visible.maxX || frame.minY < visible.minY || frame.minX < visible.minX || frame.maxY > visible.maxY {
            frame.origin = NSPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2)
        }
        return frame.integral
    }

    /// Khung chuẩn của cửa sổ mới (nội dung 1200×780).
    static var standardWindowSize: CGSize {
        NSWindow.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 1200, height: 780),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]).size
    }

    private static func defaultFrame() -> NSRect {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var frame = NSRect(origin: .zero, size: standardWindowSize)
        frame.origin = NSPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2)
        return frame.integral
    }

    /// Cửa sổ đang ở trước; không có thì đưa cửa sổ đầu tiên lên, không có cửa sổ nào thì mở cửa sổ mới.
    func ensureFront() -> InkWindowController {
        if let front, windows.contains(where: { $0 === front }) { return front }
        if let c = windows.first {
            if c.window.isMiniaturized { c.window.deminiaturize(nil) }
            c.window.makeKeyAndOrderFront(nil)
            front = c
            return c
        }
        return newWindow()
    }

    func controller(containing tabID: UUID) -> InkWindowController? {
        windows.first { $0.tabs[tabID] != nil }
    }

    /// Chọn tab và đưa cửa sổ của nó lên trước (kể cả khi đang thu nhỏ).
    func reveal(tabID: UUID) {
        guard let c = controller(containing: tabID) else { return }
        c.select(tabID)
        if c.window.isMiniaturized { c.window.deminiaturize(nil) }
        c.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        front = c
    }

    /// Mở sổ ở tab mới ngay bên phải tab đang chọn của `controller`; sổ đã mở ở đâu đó → chọn tab đó.
    func openInNewTab(_ notebook: UUID, from controller: InkWindowController) {
        if let tab = controller.selectedTab, refuseIfBeingRewritten(notebook, tab) { return }
        if let owner = registry.owner(of: notebook) { reveal(tabID: owner); return }
        let tab = TabModel()
        controller.insertTabAfterSelected(tab)
        open(notebook, in: tab)
    }

    /// Mở sổ ở cửa sổ mới (xếp so le theo cửa sổ trước); sổ đã mở ở đâu đó → chọn tab đó.
    func openInNewWindow(_ notebook: UUID) {
        if let tab = activeTab ?? front?.selectedTab, refuseIfBeingRewritten(notebook, tab) { return }
        if let owner = registry.owner(of: notebook) { reveal(tabID: owner); return }
        let tab = TabModel()
        newWindow(tabs: [tab], cascadeFrom: front)
        open(notebook, in: tab)
    }

    /// Chuyển tab sang cửa sổ mới (không đóng/mở lại sổ). Không làm khi cửa sổ chỉ có 1 tab hoặc tab đang bận.
    func moveTabToNewWindow(_ tabID: UUID) {
        guard let source = controller(containing: tabID), source.strip.count > 1,
              let tab = source.tabs[tabID], !tab.isBusy,
              let moved = source.takeTab(tabID) else { return }
        newWindow(tabs: [moved], cascadeFrom: source)
    }

    /// Thanh tab mà tab đang chạy theo con trỏ (cửa sổ `excluding`, tab nằm dưới `p` — toạ độ màn hình —, đỉnh cửa
    /// sổ cao hơn `p` một đoạn `grab.y`, mép trái tab lệch trái con trỏ `grab.x`) vào: cửa sổ InkNote trên cùng (bỏ
    /// qua cửa sổ chạy theo, cửa sổ ẩn, trong suốt, thu nhỏ, toàn màn hình, đang có sheet) có bề ngang chứa `p` mà
    /// dải tab của tab chạy theo chồng lên thanh của nó
    /// (`TabBarGeometry.floatingTabJoinsBar`: vào ngay khi hai dải chạm nhau, nên đèn giao thông của cửa sổ chạy theo
    /// không đè lên các tab). `p` nằm trên nội dung một cửa sổ ở trước → không có. Chỉ số chèn tính trên thanh có thêm
    /// 1 chỗ, theo tâm tab.
    func barHit(at p: CGPoint, grab: CGPoint, excluding: InkWindowController?) -> TabDragMachine.BarHit? {
        for number in NSWindow.windowNumbers(options: []) ?? [] {
            guard let w = NSApp.window(withWindowNumber: number.intValue) as? InkWindow, let c = w.controller,
                  c !== excluding, windows.contains(where: { $0 === c }),
                  w.isVisible, w.alphaValue > 0, !w.isMiniaturized, !c.isFullScreen,
                  w.attachedSheet == nil else { continue }
            let joins = (w.frame.minX...w.frame.maxX).contains(p.x)
                && TabBarGeometry.floatingTabJoinsBar(cursorY: p.y, grabY: grab.y,
                                                      barMinY: w.frame.maxY - TabBarGeometry.height, barMaxY: w.frame.maxY)
            guard joins else {
                if w.frame.contains(p) { return nil }   // trên nội dung cửa sổ này
                continue
            }
            let g = c.tabBarGeometry(barWidth: c.tabBarWidth, slots: c.strip.count + 1)
            // Chỗ theo tâm tab (như các bước sau khi vào, `TabDragController.move`), không theo con trỏ: nắm lệch tâm
            // thì bước kế không đổi chỗ ngay (các tab khác không trượt hai lần).
            let index = g.insertionIndex(centerX: p.x - w.frame.minX - g.leadingInset - grab.x + g.tabWidth / 2,
                                         scrollOffset: g.clampedOffset(c.scrollOffset))
            return TabDragMachine.BarHit(window: c.id, index: index)
        }
        return nil
    }

    func windowDidBecomeMain(_ c: InkWindowController) {
        if windows.contains(where: { $0 === c }) { front = c }
    }

    func windowWillClose(_ c: InkWindowController) {
        windows.removeAll { $0 === c }
        if front === c {
            front = NSApp.orderedWindows.lazy
                .compactMap { ($0 as? InkWindow)?.controller }
                .first { next in next !== c && self.windows.contains { $0 === next } }
                ?? windows.first
        }
    }

    /// Menu lệnh (`menu`) quan sát thanh tab của `front` và tab đang chọn của nó (nối lại khi một trong hai đổi).
    private func watchFront() {
        frontWatch = []
        tabWatch = nil
        guard let c = front else { return }
        let menu = self.menu
        c.$strip
            .sink { _ in menu.objectWillChange.send() }
            .store(in: &frontWatch)
        // `$strip` phát trong willSet: dùng id được phát ra (tab đã có trong `c.tabs`).
        c.$strip.map(\.selected).removeDuplicates()
            .sink { [weak self, weak c] selected in
                guard let self else { return }
                self.tabWatch = selected.flatMap { c?.tabs[$0] }?.objectWillChange
                    .sink { _ in menu.objectWillChange.send() }
            }
            .store(in: &frontWatch)
    }

    // MARK: - Cài đặt

    /// Tab thư viện đang hiện Cài đặt (cửa sổ trước trước); không có thì nil.
    var settingsTab: TabModel? {
        let ordered = (front.map { [$0] } ?? []) + windows.filter { $0 !== front }
        return ordered.lazy.flatMap(\.orderedTabs).first { $0.isLibrary && $0.libraryPane == .settings }
    }
    var isSettingsOpen: Bool { settingsTab != nil }

    /// ⌘, / "Cài đặt…": Cài đặt là một vùng của tab thư viện (thanh bên vẫn hiện). Tab đang chọn của cửa sổ trước là tab
    /// thư viện → chuyển nó sang Cài đặt; không thì chọn tab thư viện đầu tiên của cửa sổ đó; không có thì thêm một tab
    /// thư viện; chưa có cửa sổ nào → cửa sổ mới với một tab thư viện đang hiện Cài đặt. Luôn đưa cửa sổ lên trước.
    func showSettings() {
        guard let c = front ?? windows.first else {
            let tab = TabModel()
            tab.libraryPane = .settings
            newWindow(tabs: [tab])
            return
        }
        let tab: TabModel
        if let selected = c.selectedTab, selected.isLibrary {
            tab = selected
        } else if let library = c.orderedTabs.first(where: \.isLibrary) {
            tab = library
        } else {
            tab = TabModel()
            c.insertTabAfterSelected(tab)
        }
        tab.libraryPane = .settings
        reveal(tabID: tab.id)
    }

    // MARK: - Tìm tab

    /// Mọi tab đang mở: `front` trước, rồi các cửa sổ còn lại theo thứ tự; tab của mỗi cửa sổ theo thứ tự trên dải. Tab
    /// đang chọn của mỗi cửa sổ: `now` (`lastViewed` chỉ đổi khi chọn / bỏ chọn).
    func openTabItems(now: Date) -> [TabSearch.OpenItem] {
        let ordered = (front.map { [$0] } ?? []) + windows.filter { $0 !== front }
        return ordered.flatMap { c in
            c.orderedTabs.map { tab in
                let kind: NotebookKind? = switch tab.kind {
                case .library: nil
                case .whiteboard: .whiteboard
                case .notebook: .notebook
                }
                return TabSearch.OpenItem(id: tab.id, window: c.id, title: tab.title, kind: kind,
                                          lastViewed: c.strip.selected == tab.id ? now : tab.lastViewed)
            }
        }
    }

    /// Mở lại một tab đã đóng từ `controller`. Sổ không còn trong thư viện → báo `missingNotebookMessage` ở tab đang
    /// chọn; còn lại `openInNewTab` (sổ đang mở ở đâu đó → chọn tab đó). Mục rời danh sách trong cả hai trường hợp, trừ
    /// khi sổ đang bị tác vụ thư viện ghi lại (`openInNewTab` báo bận, mục còn đó).
    func reopenClosed(_ item: ClosedTab, in controller: InkWindowController) {
        guard !refuseIfChangingLibrary(controller.selectedTab) else { return }
        guard library.notebooks.contains(where: { $0.id == item.notebook }) else {
            controller.selectedTab?.errorMessage = Self.missingNotebookMessage
            recentlyClosed.remove(notebook: item.notebook)
            return
        }
        let busy = libraryBusy?.notebook == item.notebook
        openInNewTab(item.notebook, from: controller)
        if !busy { recentlyClosed.remove(notebook: item.notebook) }
    }

    // MARK: - Sổ trong tab

    /// Mở sổ trong `tab` (tab thư viện). Sổ đã mở ở tab nào đó (kể cả tab này) → chọn tab đó.
    func open(_ notebook: UUID, in tab: TabModel) {
        guard !refuseIfChangingLibrary(tab) else { return }
        if let owner = registry.owner(of: notebook) { reveal(tabID: owner); return }
        guard !refuseIfBeingRewritten(notebook, tab) else { return }
        if tab.editor != nil, !backToLibrary(tab) { return }
        guard tab.isLibrary else { return }   // đang mở sổ khác: lớp phủ bận chặn thao tác, bỏ qua
        let meta = library.notebooks.first { $0.id == notebook }
        tab.setOpening(notebook, title: meta?.title ?? "", kind: meta?.kind == .whiteboard ? .whiteboard : .notebook)
        let library = self.library
        Task {
            let outcome = await registry.open(notebook, in: tab.id) {
                try await NotebookEditor.open(id: notebook, library: library)
            }
            let stillOpening: Bool = { if case .opening(notebook) = tab.content { return true } else { return false } }()
            switch outcome {
            case .opened(let editor):
                if stillOpening {
                    tab.setEditor(editor)
                    watchSaves(of: editor)
                } else {
                    registry.release(notebook, from: tab.id)
                    editor.close()
                }
            case .alreadyOpen(let owner):
                if stillOpening { tab.setLibrary() }
                reveal(tabID: owner)
            case .failed(let error):
                if stillOpening { tab.setLibrary() }
                tab.errorMessage = "Không mở được sổ tay: \(error.localizedDescription)"
            case .abandoned(let editor):
                editor.close()
            }
        }
    }

    /// Lưu và đóng sổ của tab, tab hiện lại thư viện. Lưu lỗi → `closeFailure` (có "Đóng không lưu"), trả `false`.
    /// `force`: đóng kể cả khi lưu lỗi (người dùng đã chọn "Đóng không lưu").
    @discardableResult
    func backToLibrary(_ tab: TabModel, force: Bool = false, failureAction: TabModel.PendingClose = .backToLibrary) -> Bool {
        guard let editor = tab.editor else { return tab.isLibrary }
        if force {
            editor.close()
        } else if !editor.closeIfSaved() {
            tab.closeFailure = (Self.saveFailureMessage(editor), failureAction)
            return false
        }
        registry.release(editor.id, from: tab.id)
        saveWatch[editor.id] = nil
        library.reload()
        tab.setLibrary()
        return true
    }

    static func saveFailureMessage(_ editor: NotebookEditor) -> String {
        let title = editor.notebook.title.isEmpty ? TabModel.untitled : editor.notebook.title
        return "Không lưu được “\(title)”. Kiểm tra dung lượng đĩa hoặc quyền ghi, các thay đổi gần nhất có thể bị mất."
    }

    /// Mỗi lần sổ lưu xong → nạp lại thư viện (debounce 0,5 s) để thẻ ở mọi cửa sổ có thumbnail mới.
    private func watchSaves(of editor: NotebookEditor) {
        saveWatch[editor.id] = editor.didSave
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.library.reload() }
    }

    // MARK: - Tác vụ thư viện

    /// Chạy một tác vụ thư viện nền (đổi tên, nhân bản…); chỉ `tab` hiện lớp phủ bận, mọi tab khoá thao tác thay đổi.
    func runLibraryTask(_ message: String, from tab: TabModel, notebook: UUID? = nil,
                        _ work: @escaping @MainActor () async -> Void) {
        guard libraryBusy == nil else { return }
        libraryBusy = LibraryBusy(message: message, tab: tab.id, notebook: notebook)
        Task {
            await work()
            libraryBusy = nil
        }
    }

    /// ⌘N: hiện sheet "sổ mới" trên tab đang chọn (không đóng gì; sổ tạo ra mở theo `targetTab(for:)`). Tab đang hiện
    /// Cài đặt thì về xem sổ trước.
    func requestNewNotebook() {
        guard let tab = activeTab ?? ensureFront().selectedTab, !refuseIfLibraryBusy(tab) else { return }
        tab.libraryPane = .browse   // đang hiện Cài đặt: về xem sổ để thấy sổ mới
        tab.showNewNotebookSheet = true
    }

    func createNotebook(title: String, style: PaperStyle, size: PageSizePreset, color: RGBA, from tab: TabModel) {
        guard !refuseIfLibraryBusy(tab) else { return }   // sheet mở từ trước khi thư viện bận (vd. đang chuyển thư mục)
        do {
            let id = try library.createNotebook(title: title, style: style, size: size, paperColor: color)
            open(id, in: targetTab(for: tab))
        } catch {
            tab.errorMessage = "Không tạo được sổ tay: \(error.localizedDescription)"
        }
    }

    func newWhiteboard(from tab: TabModel) {
        guard !refuseIfLibraryBusy(tab) else { return }
        tab.libraryPane = .browse
        do {
            let id = try library.createWhiteboard(title: "Bảng trắng mới")
            open(id, in: targetTab(for: tab))
        } catch {
            tab.errorMessage = "Không tạo được bảng trắng: \(error.localizedDescription)"
        }
    }

    /// Nhập một file PDF / Word / … thành sổ tay mới rồi mở nó (chạy nền, `tab` hiện lớp phủ bận).
    func importDocument(from tab: TabModel) {
        guard !refuseIfLibraryBusy(tab) else { return }
        tab.libraryPane = .browse   // đang hiện Cài đặt: về xem sổ, bảng chọn file hiện trên thư viện
        let panel = NSOpenPanel()
        panel.allowedContentTypes = DocumentImporter.allowedTypes
        panel.allowsMultipleSelection = false
        panel.message = "Chọn file PDF, Word (.docx/.doc), RTF, TXT/MD hoặc ảnh"
        presentPanel(panel, in: controller(containing: tab.id)?.window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            // Thư viện bận lên trong lúc sheet mở: báo thay vì lặng lẽ bỏ file đã chọn.
            guard !refuseIfLibraryBusy(controller(containing: tab.id) != nil ? tab : ensureFront().selectedTab ?? tab) else { return }
            libraryBusy = LibraryBusy(message: "Đang nhập tài liệu…", tab: tab.id)
            let library = self.library
            Task {
                defer { libraryBusy = nil }
                do {
                    let id = try await library.createNotebook(fromDocument: url)
                    // Tính lại sau await: tab nguồn có thể đã đổi nội dung hoặc không còn.
                    open(id, in: targetTab(for: tab))
                } catch {
                    (controller(containing: tab.id) != nil ? tab : ensureFront().selectedTab)?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// Nhập các file được thả (vào thư viện, hoặc vào icon Dock khi `tab == nil`): mỗi tài liệu → một sổ tay, mọi ảnh → một
    /// bảng trắng. Sổ tạo ra mở lần lượt: cái đầu ở tab đích, mỗi cái sau ở tab mới ngay bên phải cái trước. File lỗi gom vào
    /// một thông báo ở tab cuối cùng vừa mở (hoặc tab nguồn nếu không mở được gì).
    func importDroppedFiles(_ urls: [URL], from tab: TabModel?) {
        let source = tab ?? ensureFront().selectedTab ?? TabModel()
        let drop = DocumentImporter.classifyDrop(urls)
        let unsupportedLines = drop.unsupported.map { Self.unsupportedLine($0) }
        guard !drop.documents.isEmpty || !drop.images.isEmpty else {
            if !unsupportedLines.isEmpty { source.errorMessage = Self.dropFailureMessage(unsupportedLines) }
            return
        }
        guard !refuseIfLibraryBusy(source) else { return }
        libraryBusy = LibraryBusy(message: "Đang nhập tài liệu…", tab: source.id)
        let library = self.library
        Task {
            defer { libraryBusy = nil }
            var created: [UUID] = []
            var failures: [String] = []
            for url in drop.documents {
                do { created.append(try await library.createNotebook(fromDocument: url)) }
                catch { failures.append(Self.failureLine(url, error)) }
            }
            if !drop.images.isEmpty {
                do {
                    let board = try await library.createWhiteboard(fromImages: drop.images)
                    created.append(board.id)
                    failures += board.unreadable.map { Self.failureLine($0, ImportError.unreadable) }
                } catch {
                    // Cả bộ ảnh hỏng: ghi từng file kèm lý do chung.
                    failures += drop.images.map { Self.failureLine($0, error) }
                }
            }
            failures += unsupportedLines
            // Tính lại sau await: tab nguồn có thể đã đổi nội dung hoặc không còn.
            var last: TabModel?
            for id in created {
                let target: TabModel
                if let previous = last {
                    target = targetTab(for: previous)
                } else if let tab {
                    target = targetTab(for: tab)
                } else {
                    target = TabModel()
                    ensureFront().insertTabAfterSelected(target)
                }
                open(id, in: target)
                last = target
            }
            guard !failures.isEmpty else { return }
            let errorTab = last ?? (controller(containing: source.id) != nil ? source : ensureFront().selectedTab ?? source)
            errorTab.errorMessage = Self.dropFailureMessage(failures)
        }
    }

    /// Dòng cho file không hỗ trợ: tên file đã nằm ở đầu dòng nên không lặp lại trong lý do.
    private static func unsupportedLine(_ url: URL) -> String {
        "• \(url.lastPathComponent): Định dạng chưa hỗ trợ"
    }

    private static func failureLine(_ url: URL, _ error: Error) -> String {
        "• \(url.lastPathComponent): \(error.localizedDescription)"
    }

    private static func dropFailureMessage(_ lines: [String]) -> String {
        "Không nhập được:\n" + lines.joined(separator: "\n")
    }

    /// Tab thư viện → chính nó; tab đang mở sổ → tab mới ngay bên phải, cùng cửa sổ; tab không còn → tab mới ở cửa sổ trước.
    func targetTab(for source: TabModel) -> TabModel {
        guard let c = controller(containing: source.id) else {
            let tab = TabModel()
            ensureFront().insertTabAfterSelected(tab)
            return tab
        }
        if source.isLibrary { return source }
        let tab = TabModel()
        c.insertTab(tab, at: (c.strip.index(of: source.id) ?? c.strip.count - 1) + 1)
        return tab
    }

    // MARK: - Thoát app

    /// Thoát app. Có tab bận ở bất kỳ cửa sổ nào hoặc tác vụ thư viện đang chạy → huỷ thoát, không lưu/đóng gì. Còn
    /// lại chốt mọi sổ ở mọi cửa sổ (không dừng giữa chừng: sổ lưu được vẫn được lưu) mà không đóng tab hay cửa sổ nào;
    /// có sổ lưu lỗi → đưa tab lỗi đầu tiên lên (thông báo có "Đóng không lưu", `.quit`), huỷ thoát. Mọi sổ lưu được
    /// → đóng mọi editor, thoát.
    func shouldTerminate() -> NSApplication.TerminateReply {
        let all = windows.flatMap(\.orderedTabs)
        guard !refuseCloseIfBusy(all, quitting: true) else { return .terminateCancel }
        var failed: [TabModel] = []
        for tab in all {
            guard let editor = tab.editor, !editor.flushAll() else { continue }
            tab.closeFailure = (Self.saveFailureMessage(editor), .quit)
            failed.append(tab)
        }
        guard failed.isEmpty else {
            presentCloseFailure(failed)
            return .terminateCancel
        }
        // Sổ ẩn của lớp vẽ màn hình: lưu lỗi → báo như tab (OK = không thoát, "Đóng không lưu" = vẫn thoát).
        let overlay = ScreenOverlayController.shared
        if !overlay.flush(), let editor = overlay.editor, !confirmQuitDiscardingOverlay(editor) { return .terminateCancel }
        for tab in all { tab.editor?.close() }
        return .terminateNow
    }

    /// Lớp vẽ màn hình không có tab để gắn thông báo: cùng nội dung và nút như thông báo lưu lỗi của tab, dạng `NSAlert`.
    /// `true` = người dùng chọn "Đóng không lưu".
    private func confirmQuitDiscardingOverlay(_ editor: NotebookEditor) -> Bool {
        // Ở Vẽ, panel (mức statusBar) nằm trên hộp thoại modal và nuốt chuột: về Dùng máy để bấm được nút.
        if ScreenOverlayController.shared.mode == .draw { ScreenOverlayController.shared.request(.useComputer) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Có lỗi"
        alert.informativeText = Self.saveFailureMessage(editor)
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Đóng không lưu").hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
