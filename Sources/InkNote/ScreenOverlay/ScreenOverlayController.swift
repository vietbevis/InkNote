import AppKit
import Combine
import InkNoteCore

/// Lớp vẽ trên màn hình: một sổ ẩn (`.screen-overlay`) mở bằng `NotebookEditor` thường, mỗi màn hình một panel
/// trong suốt hiện trang của màn hình đó. Chế độ suy ra từ công cụ đang chọn của editor (Cuộn = Dùng máy).
@MainActor
final class ScreenOverlayController: ObservableObject {
    static let shared = ScreenOverlayController()
    /// Probe: không chặn bằng `NSAlert` khi bật lỗi.
    static var suppressAlerts = false

    @Published private(set) var mode: ScreenOverlayMode = .off
    var isOn: Bool { mode != .off }
    /// Mở một lần ở lần bật đầu tiên và giữ suốt đời app.
    private(set) var editor: NotebookEditor?
    @Published private(set) var lastError: String?
    /// Đang mở sổ ẩn (lần bật đầu tiên); nhấn lại trong lúc này bị bỏ qua.
    private(set) var openTask: Task<Void, Never>?
    /// Panel theo thứ tự màn hình (`NSScreen.screens`).
    private(set) var panels: [ScreenOverlayPanel] = []
    private(set) var toolbarPanel: ScreenOverlayToolbarPanel?

    private var machine = ScreenOverlayModeMachine(lastDrawItem: .pen(.ballpoint))
    private var panelsByKey: [String: ScreenOverlayPanel] = [:]
    private var subscriptions: Set<AnyCancellable> = []
    private var screenObserver: NSObjectProtocol?
    /// Chế độ mà panel đang thể hiện (để biết lúc vào / rời Vẽ).
    private var appliedMode: ScreenOverlayMode = .off
    /// App đang ở trước và cửa sổ key của InkNote lúc vào Vẽ: trả bàn phím lại khi rời Vẽ.
    private var appBeforeDraw: NSRunningApplication?
    private weak var keyWindowBeforeDraw: NSWindow?

    private init() {}

    // MARK: - Lệnh

    /// ⌃⌥D: tắt → Vẽ (công cụ vẽ gần nhất); Vẽ ↔ Dùng máy.
    func toggle() {
        guard let editor else { return open { $0.toggle() } }
        editor.select(machine.toggle(current: currentItem(editor)))
        sync()
    }

    func request(_ target: ScreenOverlayMode) {
        guard let editor else {
            if target != .off { open { $0.request(target) } }
            return
        }
        if target == .off {
            editor.endAllTextEditing()
            machine.turnOff()
            sync()
            editor.saveNow()
            return
        }
        if let item = machine.request(target, current: currentItem(editor)) { editor.select(item) }
        sync()
    }

    /// Thoát app: ghi sổ ẩn ngay (đồng bộ). `false` = ghi lỗi, sổ vẫn còn thay đổi chưa lưu. Chưa từng bật → `true`.
    @discardableResult
    func flush() -> Bool {
        guard let editor else { return true }
        return editor.flushAll()
    }

    /// Đổi thư mục lưu sổ: lưu sổ ẩn rồi tắt hẳn (đóng panel, thanh công cụ và editor), để lần bật sau mở ở thư mục
    /// mới. Chưa từng bật → `true`; lưu lỗi → `false`, không tắt gì.
    func shutDown() -> Bool {
        guard let editor else { return true }
        guard flush() else { return false }
        request(.off)
        for panel in panelsByKey.values {
            panel.orderOut(nil)
            editor.unregister(pageID: panel.pageID)
            panel.close()
        }
        panelsByKey = [:]
        panels = []
        toolbarPanel?.orderOut(nil)
        toolbarPanel?.close()
        toolbarPanel = nil
        subscriptions = []
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        appliedMode = .off
        editor.close()
        self.editor = nil
        return true
    }

    private func currentItem(_ editor: NotebookEditor) -> RailItem {
        RailItem.current(tool: editor.tool, penStyle: editor.penStyle)
    }

    // MARK: - Mở sổ ẩn

    /// Đang đổi thư mục lưu sổ: không mở sổ ẩn (thư mục cũ đang được chép rồi xoá). Sổ ẩn đã mở thì việc đổi thư mục
    /// tự lưu và tắt nó (`shutDown()`) trước khi chép; một lần mở đang dở được đợi xong trước đó.
    var isBlockedByLibraryChange: Bool { WindowManager.shared.isChangingLibrary }

    private func open(then action: @escaping (ScreenOverlayController) -> Void) {
        guard openTask == nil else { return }
        guard !isBlockedByLibraryChange else { NSSound.beep(); return }
        let screens = ScreenDisplays.current()
        let root = WindowManager.shared.libraryRoot   // không cần nạp thư viện; đổi thư mục thì mở ở thư mục mới
        openTask = Task { @MainActor [weak self] in
            defer { self?.openTask = nil }
            do {
                let opened = try await NotebookEditor.openScreenOverlay(libraryRoot: root, displays: screens.map(\.display))
                guard let self else { return }
                self.lastError = nil
                self.attach(opened.editor)
                self.layoutPanels(screens, pages: opened.pages)
                action(self)
            } catch {
                guard let self else { return }
                self.lastError = error.localizedDescription
                self.presentError(error.localizedDescription)
            }
        }
    }

    private func attach(_ editor: NotebookEditor) {
        self.editor = editor
        machine = ScreenOverlayModeMachine(lastDrawItem: currentItem(editor))
        // `@Published` phát trong willSet: dùng giá trị mới được truyền vào, không đọc lại thuộc tính vừa đổi.
        editor.$tool
            .sink { [weak self, weak editor] tool in
                guard let self, let editor else { return }
                self.toolChanged(RailItem.current(tool: tool, penStyle: editor.penStyle))
            }
            .store(in: &subscriptions)
        editor.$penStyle
            .sink { [weak self, weak editor] style in
                guard let self, let editor else { return }
                self.toolChanged(RailItem.current(tool: editor.tool, penStyle: style))
            }
            .store(in: &subscriptions)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    private func toolChanged(_ item: RailItem) {
        machine.toolChanged(to: item)
        sync()
    }

    private func presentError(_ message: String) {
        guard !Self.suppressAlerts else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Không bật được Vẽ trên màn hình"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - Màn hình

    private func screensChanged() {
        guard let editor else { return }
        let screens = ScreenDisplays.current()
        let pages = editor.applyScreenLayout(screens.map(\.display))
        layoutPanels(screens, pages: pages)
        toolbarPanel?.ensureOnScreen()
    }

    /// Thêm, bỏ hoặc đổi khung panel cho khớp các màn hình đang nối (`pages`: khoá màn hình → id trang).
    private func layoutPanels(_ screens: [(screen: NSScreen, display: ScreenDisplay)], pages: [String: UUID]) {
        guard let editor else { return }
        let keys = ScreenOverlayLayout.keys(for: screens.map(\.display))
        var wanted: [(key: String, frame: NSRect, pageID: UUID)] = []
        for (key, s) in zip(keys, screens) {
            if let id = pages[key] { wanted.append((key, s.screen.frame, id)) }
        }
        let wantedIDs = Dictionary(wanted.map { ($0.key, $0.pageID) }, uniquingKeysWith: { a, _ in a })
        // Bỏ trước rồi mới tạo: `unregister(pageID:)` không được gỡ nhầm view vừa đăng ký.
        for (key, panel) in panelsByKey where wantedIDs[key] != panel.pageID {
            panel.orderOut(nil)
            editor.unregister(pageID: panel.pageID)
            panel.close()
            panelsByKey[key] = nil
        }
        var ordered: [ScreenOverlayPanel] = []
        for w in wanted {
            let panel: ScreenOverlayPanel
            if let existing = panelsByKey[w.key] {
                panel = existing
                if panel.frame != w.frame { panel.setFrame(w.frame, display: true) }
            } else {
                panel = ScreenOverlayPanel(frame: w.frame, pageID: w.pageID, editor: editor)
                editor.register(panel.canvas)
                panelsByKey[w.key] = panel
            }
            ordered.append(panel)
        }
        panels = ordered
        if toolbarPanel == nil { toolbarPanel = ScreenOverlayToolbarPanel(controller: self, editor: editor) }
        apply()
    }

    // MARK: - Áp chế độ lên panel

    private func sync() {
        if mode != machine.mode { mode = machine.mode }
        apply()
    }

    /// Panel hiện khi bật; chỉ nhận chuột ở Vẽ. Vào Vẽ: panel dưới con trỏ thành key (không kích hoạt InkNote).
    /// Rời Vẽ: không panel nào còn key, bàn phím về lại app trước đó.
    private func apply() {
        let target = machine.mode
        let wasDrawing = appliedMode == .draw
        appliedMode = target
        for p in panels { p.ignoresMouseEvents = !machine.acceptsMouse }
        guard machine.panelsVisible else {
            let hadKey = panels.contains { $0.isKeyWindow }
            for p in panels where p.isVisible { p.orderOut(nil) }
            toolbarPanel?.orderOut(nil)
            if hadKey { restoreKeyboard() }
            return
        }
        // Đổi công cụ trong cùng chế độ (hoặc thêm màn hình) chỉ hiện panel còn ẩn: không giành key của thanh công cụ.
        for p in panels where !p.isVisible { p.orderFrontRegardless() }
        if let bar = toolbarPanel, !bar.isVisible { bar.orderFrontRegardless() }
        if target == .draw, !wasDrawing {
            let front = NSWorkspace.shared.frontmostApplication
            appBeforeDraw = front == NSRunningApplication.current ? nil : front
            keyWindowBeforeDraw = NSApp.keyWindow is ScreenOverlayPanel ? nil : NSApp.keyWindow
            let mouse = NSEvent.mouseLocation
            if let keyPanel = panels.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? panels.first {
                keyPanel.makeKeyAndOrderFront(nil)
                if !(keyPanel.firstResponder is NSTextView) { keyPanel.makeFirstResponder(keyPanel.canvas) }
            }
        } else if target != .draw, wasDrawing {
            let hadKey = panels.contains { $0.isKeyWindow }
            for p in panels {
                if p.isKeyWindow {
                    p.resignKey()
                    // `resignKey()` chỉ báo tin; nếu panel vẫn là key thì rút ra rồi đưa lại lên trên.
                    if p.isKeyWindow { p.orderOut(nil) }
                }
                p.orderFrontRegardless()
            }
            if hadKey { restoreKeyboard() }
        }
    }

    /// Trả bàn phím: cửa sổ InkNote từng là key (nếu InkNote đang kích hoạt), hoặc app trước đó nếu nó vẫn ở trước.
    private func restoreKeyboard() {
        if NSApp.isActive {
            if let w = keyWindowBeforeDraw, w.isVisible, !w.isKeyWindow { w.makeKey() }
        } else if let app = appBeforeDraw, !app.isTerminated, NSWorkspace.shared.frontmostApplication == app {
            app.activate(options: [])
        }
        appBeforeDraw = nil
        keyWindowBeforeDraw = nil
    }
}
