import AppKit
import Combine
import InkNoteCore
import SwiftUI

/// Cửa sổ của InkNote (biết controller của nó, để tìm cửa sổ InkNote trong `NSApp.orderedWindows`).
final class InkWindow: NSWindow {
    weak var controller: InkWindowController?

    /// Phím tắt tab xử lý trước `super` để ô chữ không nuốt ⌃Tab: ⌃Tab / ⌃⇧Tab, ⇧⌘] / ⇧⌘[, ⌃1…⌃9.
    /// ⌘1–⌘9 không đụng tới (⌘0 và ⌘1 là thu phóng).
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let controller, controller.handleTabKey(event) { return }
        super.sendEvent(event)
    }
}

/// Một cửa sổ: dải tab có thứ tự + tab đang chọn, nội dung SwiftUI trong `NSHostingView`.
@MainActor
final class InkWindowController: NSObject, ObservableObject, NSWindowDelegate {
    static let minContentSize = NSSize(width: 980, height: 640)

    let id = UUID()
    let window: InkWindow
    unowned let manager: WindowManager
    /// Đổi tab đang chọn → theo dõi tiêu đề của tab mới (trong `didSet`: `$strip` phát trong willSet, lúc đó
    /// `selectedTab` còn là tab cũ).
    @Published private(set) var strip: TabStrip {
        didSet { if strip.selected != oldValue.selected { watchTitle(of: selectedTab) } }
    }
    @Published private(set) var isFullScreen = false
    /// Độ lệch cuộn của thanh tab (Task 7).
    @Published var scrollOffset: CGFloat = 0
    /// Tab đang kéo trong thanh tab của cửa sổ này (`TabDragController` đặt; `nil` khi không kéo).
    @Published var dragVisual: TabDragVisual?
    /// Cập nhật trước `strip` khi thêm tab và sau `strip` khi bớt tab, để `strip.selected` luôn có trong đây.
    private(set) var tabs: [UUID: TabModel]
    private var titleWatch: AnyCancellable?

    var selectedTab: TabModel? { strip.selected.flatMap { tabs[$0] } }
    var orderedTabs: [TabModel] { strip.ids.compactMap { tabs[$0] } }

    init(manager: WindowManager, tabs: [TabModel], frame: NSRect) {
        let tabs = tabs.isEmpty ? [TabModel()] : tabs
        self.manager = manager
        self.tabs = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        strip = TabStrip(ids: tabs.map(\.id), selected: tabs.first?.id)
        window = InkWindow(contentRect: frame,
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        super.init()
        window.controller = self
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentMinSize = Self.minContentSize
        window.title = "InkNote"
        window.delegate = self

        let root = WindowRootView(controller: self)
            .environmentObject(manager)
            .environmentObject(manager.library)
            .tint(Theme.accent)
            .environment(\.hostWindow, window)
            .background { WindowConfigurator() }
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.minSize]   // không ghim kích thước cửa sổ theo nội dung
        window.contentView = host
        window.setFrame(frame, display: false)

        watchTitle(of: selectedTab)
    }

    // MARK: - Tab

    func select(_ tabID: UUID) {
        guard tabs[tabID] != nil else { return }
        strip.select(tabID)
    }

    /// Chuyển tab tới chỉ số cuối cùng `index` trong dải (thả sau khi kéo đổi thứ tự).
    func moveTab(_ tabID: UUID, to index: Int) {
        strip.move(tabID, to: index)
    }

    func insertTab(_ tab: TabModel, at index: Int, select: Bool = true) {
        tabs[tab.id] = tab
        strip.insert(tab.id, at: index, select: select)
    }

    func insertTabAfterSelected(_ tab: TabModel, select: Bool = true) {
        tabs[tab.id] = tab
        strip.insertAfterSelected(tab.id, select: select)
    }

    /// Gỡ tab khỏi cửa sổ mà không lưu và không đụng tới bảng sổ đang mở (để chuyển tab sang cửa sổ khác).
    func takeTab(_ tabID: UUID) -> TabModel? {
        guard let tab = tabs[tabID] else { return nil }
        strip.remove(tabID)
        tabs[tabID] = nil
        return tab
    }

    func newLibraryTab() {
        insertTabAfterSelected(TabModel())
    }

    /// Đóng tab: tab đang mở sổ phải lưu được (lỗi → `closeFailure` "Đóng không lưu", chọn tab đó để thấy thông báo),
    /// rồi nhả khỏi bảng sổ đang mở và gỡ khỏi dải; hết tab thì đóng cửa sổ. Tab đang bận (nhập/xuất) không đóng.
    @discardableResult
    func closeTab(_ tabID: UUID, force: Bool = false) -> Bool {
        guard let tab = tabs[tabID], !tab.isBusy else { return false }
        if tab.editor != nil, !manager.backToLibrary(tab, force: force, failureAction: .closeTab) {
            select(tabID)
            return false
        }
        removeTab(tabID)
        if strip.count == 0 { window.performClose(nil) }
        return true
    }

    /// Nhả tab khỏi bảng sổ đang mở và gỡ khỏi dải (sổ của tab đã đóng hoặc tab không mở sổ).
    private func removeTab(_ tabID: UUID) {
        manager.registry.releaseAll(tab: tabID)
        strip.remove(tabID)
        tabs[tabID] = nil
    }

    /// Đóng mọi tab khác, dừng ở tab đầu tiên không đóng được.
    func closeOtherTabs(_ tabID: UUID) {
        guard tabs[tabID] != nil else { return }
        select(tabID)
        for id in strip.ids(otherThan: tabID) where !closeTab(id) { return }
    }

    func closeTabsRight(of tabID: UUID) {
        guard tabs[tabID] != nil else { return }
        select(tabID)
        for id in strip.ids(rightOf: tabID) where !closeTab(id) { return }
    }

    /// ±1, quay vòng.
    func selectNeighbor(_ offset: Int) {
        guard let current = strip.selected, let next = strip.neighbor(of: current, offset: offset) else { return }
        select(next)
    }

    /// 1…9 (9 = tab cuối).
    func selectShortcut(_ n: Int) {
        guard let id = strip.id(forShortcut: n) else { return }
        select(id)
    }

    /// Phím tắt chọn tab (gọi từ `InkWindow.sendEvent`); `true` nếu đã xử lý.
    func handleTabKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        switch (event.keyCode, flags) {
        case (48, [.control]): selectNeighbor(1)
        case (48, [.control, .shift]): selectNeighbor(-1)
        case (30, [.command, .shift]): selectNeighbor(1)
        case (33, [.command, .shift]): selectNeighbor(-1)
        case (_, [.control]):
            guard let c = event.charactersIgnoringModifiers, let n = Int(c), (1...9).contains(n) else { return false }
            selectShortcut(n)
        default: return false
        }
        return true
    }

    // MARK: - Hình học thanh tab

    /// Hình học thanh tab ở bề rộng `barWidth` (thanh trải hết chiều ngang cửa sổ).
    func tabBarGeometry(barWidth: CGFloat) -> TabBarGeometry {
        TabBarGeometry(barWidth: barWidth,
                       leadingInset: TabBarGeometry.leadingInset(isFullScreen: isFullScreen,
                                                                 trafficLightInset: Theme.Chrome.trafficLightInset),
                       slots: strip.count)
    }

    /// Hình học thanh tab theo bề rộng hiện tại của cửa sổ.
    var tabBarGeometry: TabBarGeometry {
        tabBarGeometry(barWidth: window.contentView?.bounds.width ?? window.frame.width)
    }

    // MARK: - Đóng cửa sổ

    /// Đóng cửa sổ (nút đỏ, ⇧⌘W, ⌘W ở tab cuối — đều qua `windowShouldClose`). Có tab bận (nhập/xuất, hoặc tác vụ
    /// thư viện do tab của cửa sổ này khởi động) → từ chối, không lưu/đóng gì. Còn lại thử mọi tab: tab lưu được thì
    /// đóng, tab lưu lỗi giữ nguyên; còn tab lỗi → chọn tab lỗi đầu tiên (thông báo có "Đóng không lưu",
    /// `.closeWindow`), trả `false`. Mọi tab đóng được → `true`.
    func closeAllTabs() -> Bool {
        guard !manager.refuseCloseIfBusy(orderedTabs) else { return false }
        let failed = closeSavableTabs(failureAction: .closeWindow)
        guard failed.isEmpty else {
            manager.presentCloseFailure(failed)
            return false
        }
        return true
    }

    /// Lưu và đóng mọi tab lưu được (tab không mở sổ đóng luôn); tab lưu lỗi giữ nguyên, editor còn mở, có
    /// `closeFailure` với `failureAction`. Trả các tab lỗi theo thứ tự trên dải.
    func closeSavableTabs(failureAction: TabModel.PendingClose) -> [TabModel] {
        var failed: [TabModel] = []
        for tab in orderedTabs {
            if tab.editor != nil, !manager.backToLibrary(tab, failureAction: failureAction) {
                failed.append(tab)
                continue
            }
            removeTab(tab.id)
        }
        return failed
    }

    /// Đóng cửa sổ đã hết tab (sau khi chuyển tab đi) mà không qua `windowShouldClose`. Còn tab thì không làm gì.
    func closeWithoutSaving() {
        guard strip.count == 0 else { return }
        window.close()
    }

    /// "Đóng không lưu" sau khi đóng cửa sổ thất bại ở tab `tabID`: đóng tab đó không lưu rồi đóng tiếp cửa sổ. Hết
    /// tab thì `closeTab` đã đóng cửa sổ, không đóng lần nữa.
    func closeWindowDiscardingUnsaved(_ tabID: UUID) {
        closeTab(tabID, force: true)
        if manager.windows.contains(where: { $0 === self }), strip.count > 0 { window.performClose(nil) }
    }

    /// "Đóng không lưu" sau khi thoát app thất bại ở tab `tabID`: đóng tab đó không lưu rồi thoát lại (lại qua
    /// `shouldTerminate`, nên sổ khác lưu lỗi vẫn được báo).
    func quitDiscardingUnsaved(_ tabID: UUID) {
        closeTab(tabID, force: true)
        NSApp.terminate(nil)
    }

    // MARK: - Tiêu đề cửa sổ

    /// Tab thư viện → "InkNote", còn lại → tên tab.
    private func watchTitle(of tab: TabModel?) {
        guard let tab else { titleWatch = nil; return }
        titleWatch = tab.$title
            .combineLatest(tab.$content.map { if case .library = $0 { return true } else { return false } })
            .map { title, isLibrary in isLibrary ? "InkNote" : title }
            .removeDuplicates()
            // `$title`/`$content` phát trong willSet: đặt tiêu đề (và bố cục lại cửa sổ) ở lượt kế tiếp, không ép
            // SwiftUI dựng lại giữa chừng với giá trị cũ.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.setWindowTitle($0) }
    }

    /// Đổi tiêu đề rồi bố cục lại thanh tiêu đề + ba nút đèn giao thông ngay trong cùng lượt runloop.
    private func setWindowTitle(_ title: String) {
        guard window.title != title else { return }
        window.title = title
        window.standardWindowButton(.closeButton)?.superview?.superview?.superview?.layoutSubtreeIfNeeded()
        TrafficLights.layout(in: window)
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeMain(_ notification: Notification) {
        manager.windowDidBecomeMain(self)
    }

    func windowWillEnterFullScreen(_ notification: Notification) { isFullScreen = true }
    func windowWillExitFullScreen(_ notification: Notification) { isFullScreen = false }

    func windowShouldClose(_ sender: NSWindow) -> Bool { closeAllTabs() }

    func windowWillClose(_ notification: Notification) {
        manager.windowWillClose(self)
        // Nội dung SwiftUI giữ controller (vòng tham chiếu) → gỡ sau khi cửa sổ đóng xong.
        DispatchQueue.main.async { [window] in
            window.delegate = nil
            window.contentView = nil
        }
    }
}
