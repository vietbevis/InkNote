import AppKit
import InkNoteCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Tệp thả vào Dock / mở từ Finder trước khi cửa sổ đầu tiên dựng xong; xử lý ngay sau khi khởi động.
    private var pendingOpen: [URL] = []
    /// Đã dựng xong cửa sổ đầu tiên; trước đó `application(_:open:)` chỉ xếp hàng vào `pendingOpen`.
    private var didFinishLaunching = false
    private var screenOverlayStatusItem: ScreenOverlayStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isLoginLaunch = Self.readLoginLaunch()
        #if DEBUG
        SettingsProbe.seedIfRequested()
        #endif
        let settings = AppSettingsStore.shared
        LoginItemModel.shared.refresh()   // chỉ đọc trạng thái: mục đăng nhập đã bị gỡ trong Cài đặt hệ thống thì cập nhật cờ
        PenSettingsStore.shared.resetPens(to: settings.defaultPen)
        let mode = AppLifecycleRules.launchMode(isLoginLaunch: isLoginLaunch, openWindowAtLogin: settings.openWindowAtLogin,
                                                overlayReadyAtLogin: settings.overlayReadyAtLogin)
        let manager = WindowManager.shared
        switch mode {
        case .background:
            // Mở lúc đăng nhập chỉ để sẵn sàng vẽ: không cửa sổ, không Dock, không nạp thư viện (lớp vẽ chỉ cần thư mục).
            BackgroundMode.enter()
        case .normal:
            // Cần khi chạy trực tiếp bằng `swift run` (chưa đóng gói .app).
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        #if DEBUG
        SnapshotDriver.applyAppearance()
        #endif
        if mode == .normal {
            // Khởi động: một cửa sổ, một tab thư viện.
            manager.newWindow()   // nạp thư viện (và lịch tự xoá thùng rác) trước khi dựng view
        }
        didFinishLaunching = true
        installScreenOverlayEntryPoints()
        if !pendingOpen.isEmpty {
            let urls = pendingOpen
            pendingOpen = []
            manager.importDroppedFiles(urls, from: nil)
        }
        #if DEBUG
        SnapshotDriver.runIfRequested(manager: manager)
        MenuProbe.runIfRequested(manager: manager)
        ScreenOverlayProbe.runIfRequested(manager: manager)
        SettingsProbe.runIfRequested(manager: manager)
        #endif
        #if DEBUG || INKNOTE_PROBE
        ScrollBench.runIfRequested(manager: manager)
        BoardPanBench.runIfRequested(manager: manager)
        #endif
    }

    /// Sự kiện mở ứng dụng (`kAEOpenApplication`) mang `keyAEPropData` = 'lgit' khi macOS mở app như mục đăng nhập;
    /// hoặc đối số `--login-launch` (tác tử đăng nhập dự phòng); hoặc `INKNOTE_FAKE_LOGIN_LAUNCH=1` khi cô lập (probe).
    private static func readLoginLaunch() -> Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let eventID = event?.eventID
        let prop = eventID == AEEventID(kAEOpenApplication)
            ? event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue : nil
        let env = ProcessInfo.processInfo.environment
        let isLogin = AppLifecycleRules.isLoginLaunch(
            appleEventPropData: prop, arguments: CommandLine.arguments, environment: env,
            allowFakeOverride: allowsFakeLoginLaunch(env))
        NSLog("InkNote: khởi động event=%@ prop=%@ login=%d", fourCharCode(eventID), fourCharCode(prop), isLogin ? 1 : 0)
        return isLogin
    }

    /// `INKNOTE_FAKE_LOGIN_LAUNCH` chỉ có hiệu lực ở bản debug, khi cô lập (probe): app thật không bao giờ bị ép chạy nền.
    private static func allowsFakeLoginLaunch(_ env: [String: String]) -> Bool {
        #if DEBUG
        PenSettingsStore.shouldIsolate(environment: env, xctestLoaded: NSClassFromString("XCTestCase") != nil)
        #else
        false
        #endif
    }

    /// 'oapp', 'lgit'…; không có → "-".
    private static func fourCharCode(_ code: UInt32?) -> String {
        guard let code else { return "-" }
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else { return String(format: "0x%08X", code) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// ⌃⌥D và mục trên thanh menu; bỏ qua khi chạy chụp ảnh / probe (không đăng ký phím tắt thật của máy).
    private func installScreenOverlayEntryPoints() {
        let env = ProcessInfo.processInfo.environment
        guard env["INKNOTE_SNAPSHOT_DIR"] == nil, env["INKNOTE_OVERLAY_PROBE"] == nil,
              env["INKNOTE_SETTINGS_PROBE"] == nil else { return }
        let hotKeys = HotKeyCenter.shared
        hotKeys.onPress = { ScreenOverlayController.shared.toggle() }
        let ok = hotKeys.register(keyCode: ScreenOverlayHotKey.keyCode, modifiers: ScreenOverlayHotKey.carbonModifiers)
        screenOverlayStatusItem = ScreenOverlayStatusItem(hotKeyRegistered: ok)
    }

    /// Thoát app: lưu mọi sổ ở mọi cửa sổ; có tab bận hoặc sổ lưu lỗi → huỷ thoát (xem `WindowManager.shouldTerminate`).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        WindowManager.shared.shouldTerminate()
    }

    /// Lớp vẽ màn hình đang bật: đóng cửa sổ cuối cùng không thoát app (nét vẽ vẫn ở trên màn hình).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        let quit = Self.shouldQuitAfterLastWindowClosed()
        if !quit {
            // Sau khi cửa sổ đóng xong: chỉ vào nền nếu thật sự không còn cửa sổ InkNote nào.
            DispatchQueue.main.async { BackgroundMode.enterIfIdle() }
        }
        return quit
    }

    static func shouldQuitAfterLastWindowClosed() -> Bool {
        let settings = AppSettingsStore.shared
        return AppLifecycleRules.shouldQuitAfterLastWindowClosed(
            keepRunning: settings.keepRunningAfterLastWindowClosed,
            overlayOn: ScreenOverlayController.shared.isOn,
            overlayReadyAtLogin: settings.overlayReadyAtLogin)
    }

    /// Bấm biểu tượng Dock khi không còn cửa sổ InkNote (lớp vẽ giữ app chạy): mở cửa sổ mới như lúc khởi động.
    /// Bỏ qua `hasVisibleWindows`: panel và thanh công cụ của lớp vẽ cũng tính là cửa sổ hiện.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        BackgroundMode.openInkNote()
        return true
    }

    /// Thả tệp lên biểu tượng Dock (hoặc `open -a`): tạo sổ / bảng trắng trong tab mới của cửa sổ trước.
    func application(_ application: NSApplication, open urls: [URL]) {
        NSApp.activate(ignoringOtherApps: true)
        if !didFinishLaunching {
            pendingOpen.append(contentsOf: urls)   // khởi động chưa xong
        } else {
            WindowManager.shared.importDroppedFiles(urls, from: nil)
        }
    }

    /// Menu chuột phải trên biểu tượng Dock.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let item = NSMenuItem(title: "Cửa sổ mới", action: #selector(dockNewWindow(_:)), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc private func dockNewWindow(_ sender: Any?) {
        let manager = WindowManager.shared
        manager.newWindow(cascadeFrom: manager.front)   // `newWindow` tự đưa cửa sổ lên trước
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
struct InkNoteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // `InkNote --generate-samples <thư mục>`: tạo thư viện mẫu (sổ PDF 300 trang, sổ kẻ dòng, bảng trắng ~50k nét) rồi thoát.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--generate-samples") {
            guard args.indices.contains(i + 1) else {
                FileHandle.standardError.write(Data("Cách dùng: InkNote --generate-samples <thư mục>\n".utf8))
                exit(2)
            }
            let dir = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath, isDirectory: true)
            do {
                let ids = try SampleLibrary.generate(at: dir)
                print("Đã tạo \(ids.count) sổ mẫu trong \(dir.path)")
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Tạo thư viện mẫu thất bại: \(error)\n".utf8))
                exit(1)
            }
        }
    }

    /// Không còn `WindowGroup`: cửa sổ do `WindowManager` tạo (AppKit). Cảnh `Settings` rỗng chỉ để gắn menu lệnh.
    var body: some Scene {
        Settings { EmptyView() }
            .commands { InkNoteCommands(manager: .shared, menu: WindowManager.shared.menu) }
    }
}

/// Menu lệnh nhắm vào tab đang chọn của cửa sổ đang ở trước (`manager.activeTab` / `activeEditor`). Chạy lại khi
/// `menu` phát (cửa sổ trước, tab đang chọn hay tác vụ thư viện đổi), không theo `manager`.
struct InkNoteCommands: Commands {
    let manager: WindowManager
    @ObservedObject var menu: MenuTarget

    private var editor: NotebookEditor? { manager.activeEditor }
    /// Lệnh cần sổ: chỉ bật khi tab đang chọn mở sổ và không bận nhập/xuất.
    private var notebookDisabled: Bool { manager.activeEditor == nil || (manager.activeTab?.isBusy ?? false) }
    private var libraryBusy: Bool { manager.libraryBusy != nil }

    /// Tab đích của lệnh luôn bật: không có cửa sổ nào thì mở cửa sổ mới trước.
    private func commandTab() -> TabModel? { manager.activeTab ?? manager.ensureFront().selectedTab }

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Cài đặt…") { BackgroundMode.openSettings() }
                .keyboardShortcut(",")
        }

        CommandGroup(replacing: .newItem) {
            Button("Tab mới") { manager.ensureFront().newLibraryTab() }   // chặn khi còn sheet (trong `newLibraryTab`)
                .keyboardShortcut("t")
            Button("Cửa sổ mới") { manager.newWindow(cascadeFrom: manager.front) }
                .keyboardShortcut("n", modifiers: [.command, .control])
            Divider()
            Button("Sổ tay mới…") { manager.requestNewNotebook() }
                .keyboardShortcut("n")
                .disabled(libraryBusy)
            Button("Bảng trắng mới") { if let tab = commandTab() { manager.newWhiteboard(from: tab) } }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(libraryBusy)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Đóng tab") {
                if let c = manager.front, let id = c.strip.selected { c.closeTabFromCommand(id) }
            }
            .keyboardShortcut("w")
            .disabled(manager.activeTab?.isBusy ?? false)
            Button("Đóng cửa sổ") { if let c = manager.front, !c.refuseWhileSheet() { c.window.performClose(nil) } }   // bận / lưu lỗi: `closeAllTabs` từ chối
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }

        CommandGroup(before: .windowList) {
            // Không gán `keyboardShortcut`: ⌃⌥D thuộc về phím tắt toàn hệ thống (Carbon).
            Button("Vẽ trên màn hình (\(ScreenOverlayHotKey.display))") { ScreenOverlayController.shared.toggle() }
                .disabled(manager.isChangingLibrary)
            Button("Tab kế") { manager.front?.selectNeighbor(1) }
                .keyboardShortcut(.tab, modifiers: .control)
            Button("Tab trước") { manager.front?.selectNeighbor(-1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
            Button("Tìm tab") { manager.ensureFront().tabSearch.toggle() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
        }
        // (M4) Trong lúc nhập/xuất chạy nền: khoá tạo mới, nhập/xuất, lệnh trang và việc rời trình soạn.

        CommandGroup(replacing: .undoRedo) {
            Button("Hoàn tác") { performUndo(redo: false) }
                .keyboardShortcut("z")
            Button("Làm lại") { performUndo(redo: true) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }

        CommandMenu("Trang") {
            Group {
                Button("Thêm trang mới") { editor?.addPage() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Nhân bản trang hiện tại") {
                    if let e = editor { e.duplicatePage(at: e.currentPageIndex) }
                }
                Button("Xoá trang hiện tại") {
                    if let e = editor { e.deletePage(at: e.currentPageIndex) }
                }
            }
            .disabled((editor?.notebook.isWhiteboard ?? true) || notebookDisabled)
            Divider()
            Button("Chèn ảnh…") { editor?.insertImagesWithPanel(in: manager.front?.window) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(notebookDisabled)
            Button("Nhập PDF / Word / tài liệu…") {
                if let e = editor { e.importDocumentsWithPanel(in: manager.front?.window) } else if let tab = commandTab() { manager.importDocument(from: tab) }
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(editor != nil ? notebookDisabled : libraryBusy)
            Divider()
            Group {
                Button("Xuất PDF…") { editor?.exportPDFWithPanel(in: manager.front?.window) }
                    .keyboardShortcut("e")
                Button("Xuất trang hiện tại thành PNG…") { editor?.exportCurrentPagePNG(in: manager.front?.window) }
            }
            .disabled(notebookDisabled)
            Divider()
            Button("Về thư viện") { if let tab = manager.activeTab { manager.backToLibrary(tab) } }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(notebookDisabled)
        }

        CommandMenu("Thu phóng") {
            Group {
                Button("Phóng to") { editor?.commands.send(.zoomIn) }
                    .keyboardShortcut("=")
                Button("Thu nhỏ") { editor?.commands.send(.zoomOut) }
                    .keyboardShortcut("-")
                Button("Vừa chiều rộng") { editor?.commands.send(.fitWidth) }
                    .keyboardShortcut("0")
                Button("Kích thước thật (100%)") { editor?.commands.send(.actualSize) }
                    .keyboardShortcut("1")
            }
            .disabled(notebookDisabled)
        }
    }

    /// Sheet / alert / panel hoặc ô chữ đang nhận phím → ⌘Z đi theo chuỗi responder (không đụng nét vẽ của sổ phía
    /// sau). Còn lại hoàn tác trên trang của tab đang chọn.
    @MainActor
    private func performUndo(redo: Bool) {
        let key = NSApp.keyWindow
        let inkWindow = key is InkWindow
        let textView = (key as? InkWindow)?.firstResponder as? NSTextView
        if !inkWindow || textView != nil {
            if let um = textView?.undoManager {
                if redo { um.redo() } else { um.undo() }
            } else {
                NSApp.sendAction(Selector(redo ? "redo:" : "undo:"), to: nil, from: nil)
            }
            return
        }
        guard !notebookDisabled else { return }
        if redo { editor?.redo() } else { editor?.undo() }
    }
}
