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
final class InkWindowController: NSObject, ObservableObject, NSWindowDelegate, NSMenuItemValidation {
    static let minContentSize = NSSize(width: 980, height: 640)

    let id = UUID()
    let window: InkWindow
    unowned let manager: WindowManager
    /// Đổi tab đang chọn → ẩn view của tab cũ (nếu tab còn trong cửa sổ), hiện view của tab mới và theo dõi tiêu đề
    /// của nó (trong `didSet`: `$strip` phát trong willSet, lúc đó `selectedTab` còn là tab cũ).
    @Published private(set) var strip: TabStrip {
        didSet {
            guard strip.selected != oldValue.selected else { return }
            let now = manager.tabViews.now()
            if let old = oldValue.selected, let tab = tabs[old] {
                tab.lastViewed = now
                tab.view?.hide()
            }
            selectedTab?.lastViewed = now
            showSelectedView()
            watchTitle(of: selectedTab)
            manager.tabViews.scheduleEvaluation()
        }
    }
    @Published private(set) var isFullScreen = false
    /// Tâm dọc của ba nút đèn giao thông, đo xuống từ đỉnh cửa sổ (đọc từ khung nút thật sau `TrafficLights.layout`).
    @Published private(set) var trafficLightMidY: CGFloat = TabBarGeometry.height / 2
    /// Độ lệch cuộn của thanh tab.
    @Published var scrollOffset: CGFloat = 0
    /// Tab đang kéo trong thanh tab của cửa sổ này: tab của cửa sổ, hoặc tab từ cửa sổ khác vừa rê vào thanh
    /// (`TabDragController` đặt; `nil` khi không kéo).
    @Published var dragVisual: TabDragVisual?
    /// Cửa sổ đang chạy theo con trỏ khi kéo tab (`TabDragController` đặt / bỏ). Tab vào thanh của nó hiện đủ rộng ngay
    /// (nó nằm dưới con trỏ), tab rời đi mất ngay (cửa sổ ẩn đi hoặc đóng): không mọc / co. Không `@Published`.
    var isDragFloating = false
    /// Bề rộng tab giữ nguyên sau khi đóng tab bằng ✕ / chuột giữa (`closeTabFromPointer`); `nil` = bề rộng thường.
    @Published private(set) var frozenTabWidth: CGFloat?
    /// Lớp chứa view của các tab trong cửa sổ này, nằm dưới thanh tab và lấp kín nội dung cửa sổ (mỗi view lấp kín lớp).
    let tabLayer = NSView()
    /// Cập nhật trước `strip` khi thêm tab và sau `strip` khi bớt tab, để `strip.selected` luôn có trong đây.
    private(set) var tabs: [UUID: TabModel]
    private var titleWatch: AnyCancellable?
    /// `closeSavableTabs` đang chạy: tab được chọn thay tab vừa đóng chưa hiện (không dựng view cho tab sắp đóng).
    private var isClosingTabs = false

    /// Tìm tab (⌄ đầu thanh tab, ⇧⌘A) của cửa sổ này.
    lazy var tabSearch = TabSearchModel(controller: self)

    var selectedTab: TabModel? { strip.selected.flatMap { tabs[$0] } }
    /// View nội dung của tab đang chọn (gốc để dò cây view: view của tab nền ẩn nằm cạnh nó trong `tabLayer`).
    var selectedContentView: NSView? { selectedTab?.view?.hostingView }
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
        // Nội dung cửa sổ là view AppKit thường: lớp tab ở dưới, gốc SwiftUI (thanh tab) ở trên. Lớp tab không nằm trong
        // `NSHostingView` nào: một `NSHostingView` lồng trong cây của `NSHostingView` khác bị SwiftUI dựng lại cả cây
        // view (canvas tạo mới) khi chuyển sang cửa sổ khác.
        let content = NSView(frame: NSRect(origin: .zero, size: window.contentRect(forFrameRect: frame).size))
        let host = WindowChromeHostingView(rootView: root)
        host.sizingOptions = []   // không ghim kích thước cửa sổ theo nội dung (cỡ tối thiểu: `contentMinSize`)
        for view in [tabLayer, host] as [NSView] {
            view.frame = content.bounds
            view.autoresizingMask = [.width, .height]
            content.addSubview(view)
        }
        window.contentView = content
        window.setFrame(frame, display: false)

        for tab in tabs { attachHidden(tab) }
        showSelectedView()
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
        attachHidden(tab)
        strip.insert(tab.id, at: index, select: select)
    }

    func insertTabAfterSelected(_ tab: TabModel, select: Bool = true) {
        tabs[tab.id] = tab
        attachHidden(tab)
        strip.insertAfterSelected(tab.id, select: select)
    }

    /// Gỡ tab khỏi cửa sổ mà không lưu và không đụng tới bảng sổ đang mở (để chuyển tab sang cửa sổ khác). View của
    /// tab đi theo tab: `strip` ẩn nó, cửa sổ nhận tab chuyển nó sang lớp tab của mình.
    func takeTab(_ tabID: UUID) -> TabModel? {
        guard let tab = tabs[tabID] else { return nil }
        strip.remove(tabID)
        tabs[tabID] = nil
        return tab
    }

    /// Sheet / alert / panel đang gắn vào cửa sổ → lệnh tab (⌘W, ⌘T, ⌃Tab, ⌃1…9, menu ngữ cảnh) bíp và không làm gì,
    /// để không đổi tab nằm dưới hộp thoại (`performClose` cũng bị bỏ qua khi còn sheet). `true` = bị chặn.
    func refuseWhileSheet() -> Bool {
        guard window.attachedSheet != nil else { return false }
        NSSound.beep()
        return true
    }

    func newLibraryTab() {
        guard !refuseWhileSheet() else { return }
        insertTabAfterSelected(TabModel())
    }

    /// ⌘W / menu ngữ cảnh "Đóng tab": như `closeTab` nhưng bị chặn khi còn sheet.
    func closeTabFromCommand(_ tabID: UUID) {
        guard !refuseWhileSheet() else { return }
        closeTab(tabID)
    }

    /// ✕ của tab hoặc bấm chuột giữa: như `closeTab`, rồi giữ nguyên bề rộng tab như trước khi đóng (để ✕ của tab kế
    /// tiếp nằm ngay dưới con trỏ, như Chrome) tới khi `unfreezeTabWidth`. Bề rộng cũ làm tràn thanh thì không giữ.
    func closeTabFromPointer(_ tabID: UUID) {
        let width = tabBarGeometry.tabWidth
        guard closeTab(tabID), strip.count > 0 else { return }
        frozenTabWidth = width
        if !tabBarGeometry.isFrozen { frozenTabWidth = nil }
    }

    /// Bỏ giữ bề rộng tab (con trỏ rời thanh tab, có tab mới, đổi cỡ cửa sổ, bắt đầu kéo tab), có hoạt ảnh.
    func unfreezeTabWidth() {
        guard frozenTabWidth != nil else { return }
        withAnimation(Theme.animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) { frozenTabWidth = nil }
    }

    func tabBarPointerExited() { unfreezeTabWidth() }

    /// Đóng tab: tab đang mở sổ phải lưu được (lỗi → `closeFailure` "Đóng không lưu", chọn tab đó để thấy thông báo),
    /// rồi nhả khỏi bảng sổ đang mở và gỡ khỏi dải; hết tab thì đóng cửa sổ. Tab đang bận (nhập/xuất) không đóng.
    @discardableResult
    func closeTab(_ tabID: UUID, force: Bool = false) -> Bool {
        guard let tab = tabs[tabID], !tab.isBusy else { return false }
        let record = closedRecord(of: tab)   // trước `backToLibrary`: sau đó tab đã là tab thư viện
        tab.closingDisplay = (tab.title, tab.kind)
        if tab.editor != nil, !manager.backToLibrary(tab, force: force, failureAction: .closeTab) {
            tab.closingDisplay = nil
            select(tabID)
            return false
        }
        removeTab(tabID)
        if let record { manager.recentlyClosed.record(record) }
        if strip.count == 0 { window.performClose(nil) }
        return true
    }

    /// Mục "Đã đóng gần đây" của tab sắp đóng; tab không mở sổ (thư viện) → nil.
    private func closedRecord(of tab: TabModel) -> ClosedTab? {
        guard let notebook = tab.notebookID else { return nil }
        return ClosedTab(notebook: notebook, title: tab.title, kind: tab.kind == .whiteboard ? .whiteboard : .notebook,
                         closedAt: manager.tabViews.now())
    }

    /// Nhả tab khỏi bảng sổ đang mở, gỡ khỏi dải và bỏ view của nó (sổ của tab đã đóng hoặc tab không mở sổ).
    private func removeTab(_ tabID: UUID) {
        manager.registry.releaseAll(tab: tabID)
        strip.remove(tabID)
        let tab = tabs.removeValue(forKey: tabID)
        tab?.view?.tearDown()
        tab?.view = nil
    }

    // MARK: - View của tab

    /// Tab mang sẵn view (chuyển từ cửa sổ khác): đặt vào lớp tab, ẩn; `strip` hiện nó nếu tab được chọn.
    private func attachHidden(_ tab: TabModel) {
        guard let view = tab.view else { return }
        view.attach(to: tabLayer, in: window)
        view.hide()
    }

    /// Hiện view của tab đang chọn (dựng lần đầu nếu chưa có).
    private func showSelectedView() {
        guard !isClosingTabs, let tab = selectedTab else { return }
        let view = tab.view ?? TabViewHost(tab: tab, manager: manager)
        tab.view = view
        if view.isDiscarding { view.revive() }
        view.attach(to: tabLayer, in: window)
        view.show()
    }

    /// Bỏ view của tab nền `tabID` (giữ editor và bảng sổ đang mở; chọn lại tab thì dựng lại). Tab đang chọn, tab bận,
    /// tab chưa có view hoặc view đang bị bỏ: không làm gì.
    func discardView(of tabID: UUID) {
        guard let tab = tabs[tabID], strip.selected != tabID, !tab.isBusy,
              let host = tab.view, !host.isDiscarding else { return }
        host.discard { [weak tab, weak host] in
            if let tab, tab.view === host { tab.view = nil }
        }
    }

    /// Đóng mọi tab khác, dừng ở tab đầu tiên không đóng được.
    func closeOtherTabs(_ tabID: UUID) {
        guard tabs[tabID] != nil, !refuseWhileSheet() else { return }
        select(tabID)
        for id in strip.ids(otherThan: tabID) where !closeTab(id) { return }
    }

    func closeTabsRight(of tabID: UUID) {
        guard tabs[tabID] != nil, !refuseWhileSheet() else { return }
        select(tabID)
        for id in strip.ids(rightOf: tabID) where !closeTab(id) { return }
    }

    /// ±1, quay vòng.
    func selectNeighbor(_ offset: Int) {
        guard !refuseWhileSheet(), let current = strip.selected, let next = strip.neighbor(of: current, offset: offset) else { return }
        select(next)
    }

    /// 1…9 (9 = tab cuối).
    func selectShortcut(_ n: Int) {
        guard !refuseWhileSheet(), let id = strip.id(forShortcut: n) else { return }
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

    /// Hình học thanh tab ở bề rộng `barWidth` (thanh trải hết chiều ngang cửa sổ). `slots` mặc định: số tab. Có
    /// `frozenTabWidth` (vừa thanh) thì tab rộng đúng chừng đó.
    func tabBarGeometry(barWidth: CGFloat, slots: Int? = nil) -> TabBarGeometry {
        TabBarGeometry(barWidth: barWidth,
                       leadingInset: TabBarGeometry.leadingInset(isFullScreen: isFullScreen,
                                                                 trafficLightInset: Theme.Chrome.trafficLightInset),
                       slots: slots ?? strip.count,
                       frozenTabWidth: frozenTabWidth)
    }

    /// Tâm dọc của chip ⌄ Tìm tab (đo xuống từ đỉnh thanh tab): ngang tâm ba nút đèn giao thông; toàn màn hình (không
    /// có đèn trên thanh) thì giữa thanh.
    var searchChipMidY: CGFloat { isFullScreen ? TabBarGeometry.height / 2 : trafficLightMidY }

    /// `TrafficLights.layout` vừa đặt lại ba nút: đọc lại tâm dọc của chúng (ở lượt kế tiếp, không đổi giá trị
    /// `@Published` giữa lượt cập nhật view).
    func trafficLightsDidLayout() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let button = self.window.standardWindowButton(.closeButton),
                      let parent = button.superview else { return }
                let mid = self.window.frame.height - parent.convert(button.frame, to: nil).midY
                if abs(mid - self.trafficLightMidY) > 0.25 { self.trafficLightMidY = mid }
            }
        }
    }

    /// Bề rộng hiện tại của thanh tab (= bề rộng nội dung cửa sổ).
    var tabBarWidth: CGFloat { window.contentView?.bounds.width ?? window.frame.width }

    /// Hình học thanh tab theo bề rộng hiện tại của cửa sổ.
    var tabBarGeometry: TabBarGeometry { tabBarGeometry(barWidth: tabBarWidth) }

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
        isClosingTabs = true
        for tab in orderedTabs {
            let record = closedRecord(of: tab)
            tab.closingDisplay = (tab.title, tab.kind)
            if tab.editor != nil, !manager.backToLibrary(tab, failureAction: failureAction) {
                tab.closingDisplay = nil
                failed.append(tab)
                continue
            }
            removeTab(tab.id)
            if let record { manager.recentlyClosed.record(record) }
        }
        isClosingTabs = false
        showSelectedView()   // còn tab lưu lỗi: hiện tab đang chọn (dựng view nếu chưa có)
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

    // MARK: - Cắt / sao chép / dán (Edit)

    /// Cửa sổ đứng sau first responder trong chuỗi nil-target (NSWindow chuyển tiếp hành động và kiểm menu cho delegate),
    /// nên ⌘X / ⌘C / ⌘V và menu Sửa chạy dù canvas chưa là first responder. Ô chữ đang soạn nằm trước trong chuỗi: giữ
    /// cách xử lý riêng của nó.
    private var clipboardEditor: NotebookEditor? {
        guard window.attachedSheet == nil, let e = selectedTab?.editor, e.busyMessage == nil else { return nil }
        return e
    }

    @objc func cut(_ sender: Any?) { clipboardEditor?.cutSelection() }
    @objc func copy(_ sender: Any?) { clipboardEditor?.copySelection() }
    @objc func paste(_ sender: Any?) { clipboardEditor?.pasteFromClipboard(onto: nil, at: nil) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(cut(_:)), #selector(copy(_:)): return clipboardEditor?.canCopySelection ?? false
        case #selector(paste(_:)): return clipboardEditor?.pasteboardHasPastable ?? false
        default: return true
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeMain(_ notification: Notification) {
        manager.windowDidBecomeMain(self)
    }

    func windowWillEnterFullScreen(_ notification: Notification) { isFullScreen = true }
    func windowWillExitFullScreen(_ notification: Notification) { isFullScreen = false }

    func windowShouldClose(_ sender: NSWindow) -> Bool { closeAllTabs() }

    func windowWillClose(_ notification: Notification) {
        tabSearch.isOpen = false   // bỏ theo dõi trước khi controller không còn
        manager.windowWillClose(self)
        // Nội dung SwiftUI giữ controller (vòng tham chiếu) → gỡ sau khi cửa sổ đóng xong.
        DispatchQueue.main.async { [window] in
            window.delegate = nil
            window.contentView = nil
        }
    }
}
