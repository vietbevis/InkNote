#if DEBUG
import AppKit
import InkNoteCore

/// Chỉ trong bản debug: `INKNOTE_SETTINGS_PROBE=<tệp kết quả .json>` + `INKNOTE_LIBRARY_ROOT=<thư viện thử>` (không bao
/// giờ thư viện thật). `INKNOTE_SETTINGS_PROBE_PHASE` (mặc định `main`). Ghi `tên kiểm tra: true/false` theo thứ tự,
/// ảnh chụp vào `settings-shots/` cạnh tệp kết quả, rồi thoát. Thiếu thư viện thử → `{"refused":true}`.
@MainActor
enum SettingsProbe {
    static let variable = "INKNOTE_SETTINGS_PROBE"
    static let phaseVariable = "INKNOTE_SETTINGS_PROBE_PHASE"

    /// Gieo trạng thái trước khi app quyết định cách khởi động (đầu `applicationDidFinishLaunching`), chỉ trên kho cài đặt
    /// cô lập của probe. `login`: chỉ "Sẵn sàng khi đăng nhập máy"; `login-window`: cả hai lựa chọn.
    static func seedIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard !(env[variable] ?? "").isEmpty,
              PenSettingsStore.shouldIsolate(environment: env, xctestLoaded: false) else { return }
        let settings = AppSettingsStore.shared
        switch env[phaseVariable] {
        case "login":
            settings.overlayReadyAtLogin = true
            settings.openWindowAtLogin = false
        case "login-window":
            settings.overlayReadyAtLogin = true
            settings.openWindowAtLogin = true
        default: break
        }
    }

    static func runIfRequested(manager: WindowManager) {
        let env = ProcessInfo.processInfo.environment
        guard let raw = env[variable], !raw.isEmpty else { return }
        let out = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        let rootEnv = env[LibraryStore.libraryRootVariable] ?? ""
        guard !rootEnv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !LibraryStore.isUserLibrary(manager.libraryRoot) else {   // không nạp thư viện (pha `login`)
            write("{\"refused\":true}", to: out)
            NSApp.terminate(nil)
            return
        }
        let phase = env[phaseVariable] ?? "main"
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            var results: [(String, Bool)] = []
            switch phase {
            case "main": await runMain(manager: manager, into: &results,
                                       shots: out.deletingLastPathComponent().appendingPathComponent("settings-shots"))
            case "login": await runLoginLaunch(manager: manager, into: &results)
            case "login-window":
                results.append(("loginWithWindowIsNormal", !BackgroundMode.isActive && manager.windows.count == 1))
            default: results.append(("unknownPhase", false))
            }
            let body = results.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",")
            write("{\(body)}", to: out)
            try? await Task.sleep(for: .milliseconds(200))
            NSApp.terminate(nil)
        }
    }

    private static func runMain(manager: WindowManager, into results: inout [(String, Bool)], shots: URL) async {
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let settings = AppSettingsStore.shared
        let library = manager.library
        guard let controller = manager.front, let tabA = controller.selectedTab,
              let a = try? library.createNotebook(title: "Probe A", style: .blank, size: .a4Portrait, paperColor: .white),
              let b = try? library.createNotebook(title: "Probe B", style: .blank, size: .a4Portrait, paperColor: .white)
        else { results.append(("setup", false)); return }
        manager.open(a, in: tabA)
        for _ in 0..<60 where tabA.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let editorA = tabA.editor else { results.append(("setup", false)); return }

        // ⌘, qua menu chính khi cửa sổ chỉ có tab sổ: thêm đúng một tab thư viện đang hiện Cài đặt, được chọn; ⌘, lần
        // nữa không thêm tab, không thêm cửa sổ.
        let windowsBefore = NSApp.windows.count
        let tabsBefore = controller.strip.count
        SettingsView.debugGroups = []
        let handled = NSApp.mainMenu?.performKeyEquivalent(with: key(",", code: 43, mods: .command)) ?? false
        try? await Task.sleep(for: .milliseconds(500))
        guard let settingsTab = controller.selectedTab, settingsTab !== tabA else {
            results.append(("settingsOpensWithCommand", false)); return
        }
        let addedOne = controller.strip.count == tabsBefore + 1 && settingsTab.isLibrary
            && settingsTab.libraryPane == .settings && manager.isSettingsOpen
        _ = NSApp.mainMenu?.performKeyEquivalent(with: key(",", code: 43, mods: .command))
        try? await Task.sleep(for: .milliseconds(300))
        results.append(("settingsOpensWithCommand", handled && addedOne && controller.strip.count == tabsBefore + 1
            && controller.selectedTab === settingsTab && settingsTab.libraryPane == .settings
            && NSApp.windows.count == windowsBefore))

        func shot(_ name: String) -> Bool {
            controller.window.contentView?.layoutSubtreeIfNeeded()
            controller.window.displayIfNeeded()
            guard let img = WindowImage.capture(windowNumber: controller.window.windowNumber) else { return false }
            savePNG(img, to: shots.appendingPathComponent(name))
            return !WindowImage.isBlank(img)
        }
        /// Cuộn trang Cài đặt lên đầu / xuống cuối (nhóm "Vẽ trên màn hình" là nhóm cuối); trả độ lệch cuộn.
        func scroll(toBottom: Bool) async -> CGFloat {
            guard let scroll = largestScrollView(in: controller.window.contentView), let doc = scroll.documentView else {
                return -1
            }
            let bottom = max(0, doc.bounds.height - scroll.contentView.bounds.height)
            let y = toBottom == doc.isFlipped ? bottom : 0
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            try? await Task.sleep(for: .milliseconds(400))
            return toBottom ? bottom : 0
        }
        // Một trang: bút mặc định và vẽ trên màn hình cùng được dựng, không cần chọn mục nào.
        results.append(("oneSettingsPage", SettingsView.debugGroups.isSuperset(of: ["pen", "overlay"])))
        // Đầu trang và nhóm "Vẽ trên màn hình" (cuộn xuống cuối), sáng và tối.
        var topOK = true, overlayOK = true
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            _ = await scroll(toBottom: false)
            topOK = shot("top-\(suffix).png") && topOK
            let offset = await scroll(toBottom: true)
            overlayOK = offset > 0 && shot("overlay-\(suffix).png") && overlayOK
        }
        NSApp.appearance = nil
        _ = await scroll(toBottom: false)
        _ = shot("top.png")
        results.append(("settingsTopRenders", topOK))
        results.append(("overlayGroupRenders", overlayOK))

        // Nút chữ trong Cài đặt theo kịp giá trị mới nhất (không trễ một lần đổi).
        let textState = DefaultTextControls.debugState
        settings.applyTextChange(.bold)
        try? await Task.sleep(for: .milliseconds(300))
        let boldShown = textState?.current.bold == true
        settings.applyTextChange(.fontSizeStep(1))
        try? await Task.sleep(for: .milliseconds(300))
        let sizeShown = textState?.current.fontSize == settings.defaultText.fontSize && settings.defaultText.fontSize == 18
        results.append(("textControlsFollowSettings", textState != nil && boldShown && sizeShown))
        settings.applyTextChange(.bold)
        settings.applyTextChange(.fontSizeStep(-1))
        try? await Task.sleep(for: .milliseconds(200))

        // Bút mặc định: tới kho bút và tới editor đang mở.
        settings.defaultPen = DefaultPen(style: .pencil, color: RGBA.penPalette[3], width: 3.2)
        try? await Task.sleep(for: .milliseconds(300))
        let store = PenSettingsStore.shared
        let rec = store.pen(for: .pencil)
        results.append(("defaultPenReachesStore", store.lastPenStyle == .pencil && rec?.color == RGBA.penPalette[3]
            && abs((rec?.width ?? 0) - 3.2) < 0.001))
        results.append(("openEditorReloadsPen", editorA.penStyle == .pencil && abs(editorA.penWidth - 3.2) < 0.001
            && editorA.penColor == RGBA.penPalette[3]))
        try? await Task.sleep(for: .milliseconds(300))
        _ = shot("app-pencil.png")

        // Chữ mặc định: tab mới dùng, tab đã mở giữ nguyên.
        settings.defaultText = TextContent(string: "", fontSize: 24, color: .ink, bold: true)
        try? await Task.sleep(for: .milliseconds(300))
        _ = shot("app-text.png")
        controller.newLibraryTab()
        guard let tabB = controller.selectedTab, tabB !== tabA else { results.append(("newEditorUsesDefaultText", false)); return }
        manager.open(b, in: tabB)
        for _ in 0..<60 where tabB.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        let ok = tabB.editor.map { $0.textDefaults.fontSize == 24 && $0.textDefaults.bold } ?? false
        results.append(("newEditorUsesDefaultText", ok && editorA.textDefaults.fontSize == 16))

        // Bấm một mục ở thanh bên (đặt mục): rời Cài đặt, về xem sổ.
        manager.reveal(tabID: settingsTab.id)
        settingsTab.librarySection = .all
        try? await Task.sleep(for: .milliseconds(300))
        results.append(("sectionLeavesSettings", settingsTab.libraryPane == .browse && !manager.isSettingsOpen))

        // Tab đang chọn là tab sổ, cửa sổ có tab thư viện → chọn tab thư viện đó và chuyển sang Cài đặt, không thêm tab.
        manager.reveal(tabID: tabB.id)
        let tabCount = controller.strip.count
        manager.showSettings()
        try? await Task.sleep(for: .milliseconds(300))
        results.append(("settingsSelectsLibraryTab", controller.selectedTab === settingsTab
            && settingsTab.libraryPane == .settings && controller.strip.count == tabCount))

        // Tab đang chọn là tab thư viện (đang xem sổ) → chính tab đó chuyển sang Cài đặt, không thêm tab.
        settingsTab.librarySection = .recent
        try? await Task.sleep(for: .milliseconds(200))
        let browsing = settingsTab.libraryPane == .browse
        manager.showSettings()
        try? await Task.sleep(for: .milliseconds(400))
        results.append(("settingsFromLibraryTab", browsing && controller.selectedTab === settingsTab
            && settingsTab.libraryPane == .settings && controller.strip.count == tabCount))

        // Cài đặt là một vùng của tab thư viện: tab vẫn là "Thư viện" (biểu tượng, tên), không có loại tab Cài đặt.
        let items = manager.openTabItems(now: Date())
        results.append(("settingsStaysLibraryTab", settingsTab.kind == .library && settingsTab.title == TabModel.libraryTitle
            && manager.windows.flatMap(\.orderedTabs).allSatisfy { $0.isLibrary || $0.editor != nil }
            && !items.contains { $0.title == "Cài đặt" }))

        // ⌘N khi đang hiện Cài đặt: về xem sổ rồi mới hiện sheet "sổ mới".
        let newHandled = NSApp.mainMenu?.performKeyEquivalent(with: key("n", code: 45, mods: .command)) ?? false
        try? await Task.sleep(for: .milliseconds(400))
        results.append(("newNotebookLeavesSettings", newHandled && controller.selectedTab === settingsTab
            && settingsTab.libraryPane == .browse && settingsTab.showNewNotebookSheet))
        settingsTab.showNewNotebookSheet = false
        try? await Task.sleep(for: .milliseconds(400))
        manager.showSettings()
        try? await Task.sleep(for: .milliseconds(400))

        await runLoginItemChecks(scroll: scroll, shot: shot, into: &results)
        await runFolderChecks(manager: manager, controller: controller, tabA: tabA, notebookA: a,
                              outDir: shots.deletingLastPathComponent(), into: &results)
        await runLifecycleChecks(manager: manager, into: &results)
    }

    private struct InjectedLoginFailure: LocalizedError {
        var errorDescription: String? { "Lỗi đăng ký giả của probe." }
    }

    /// Mở khi đăng nhập (Cài đặt đang hiện): mục đăng nhập giả, đăng ký / gỡ đúng một lần, thông báo cần cho phép,
    /// dòng lỗi, và gỡ ở Cài đặt hệ thống thì tắt cả hai lựa chọn. Ảnh chụp: sáng và tối.
    private static func runLoginItemChecks(scroll: (Bool) async -> CGFloat, shot: (String) -> Bool,
                                           into results: inout [(String, Bool)]) async {
        let settings = AppSettingsStore.shared
        let model = LoginItemModel.shared
        guard let fake = LoginItems.shared as? FakeLoginItem, model.service === fake else {
            results.append(("realServiceNotUsed", false)); return
        }
        results.append(("realServiceNotUsed", true))
        fake.reset()
        settings.openWindowAtLogin = false
        settings.overlayReadyAtLogin = false
        model.refresh()

        // Một mục chung: bật cửa sổ đăng ký, bật lớp vẽ không đăng ký lại; tắt cái đầu chưa gỡ, tắt cái sau mới gỡ.
        model.setOpenWindowAtLogin(true)
        let afterWindowOn = fake.registerCount == 1 && model.isOn(.openWindow)
        model.setOverlayReadyAtLogin(true)
        let afterOverlayOn = fake.registerCount == 1 && model.isOn(.overlayReady)
        model.setOpenWindowAtLogin(false)
        let afterWindowOff = fake.unregisterCount == 0 && !model.isOn(.openWindow) && model.isOn(.overlayReady)
        model.setOverlayReadyAtLogin(false)
        let afterOverlayOff = fake.unregisterCount == 1 && !model.isOn(.overlayReady) && fake.status == .notRegistered
        results.append(("loginToggleRegistersOnce", afterWindowOn && afterOverlayOn && afterWindowOff && afterOverlayOff
            && !settings.openWindowAtLogin && !settings.overlayReadyAtLogin && model.errorText == nil))

        // Cần cho phép: thông báo dưới hàng "Mở InkNote khi đăng nhập máy", ô vẫn bật.
        fake.statusAfterRegister = .requiresApproval
        model.setOpenWindowAtLogin(true)
        try? await Task.sleep(for: .milliseconds(300))
        let approval = model.needsApproval && model.approvalRow == .openWindow && model.isOn(.openWindow)
        var approvalShots = true
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            _ = await scroll(false)
            approvalShots = shot("login-approval-\(suffix).png") && approvalShots
        }
        NSApp.appearance = nil
        model.openSystemSettings()
        results.append(("approvalHintShown", approval && approvalShots && fake.openSystemSettingsCount == 1))
        model.setOpenWindowAtLogin(false)
        let approvalGone = !model.needsApproval && model.approvalRow == nil

        // Lỗi đăng ký: ô "Sẵn sàng khi đăng nhập máy" trở lại tắt, dòng lỗi dưới hàng đó.
        fake.statusAfterRegister = .enabled
        fake.nextError = InjectedLoginFailure()
        model.setOverlayReadyAtLogin(true)
        try? await Task.sleep(for: .milliseconds(300))
        let failed = !settings.overlayReadyAtLogin && !model.isOn(.overlayReady) && model.errorRow == .overlayReady
            && model.errorText == LoginItemModel.errorText(InjectedLoginFailure().localizedDescription)
            && fake.registerCount == 2
        var errorShots = true
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            _ = await scroll(true)
            errorShots = shot("login-error-\(suffix).png") && errorShots
        }
        NSApp.appearance = nil
        model.setOverlayReadyAtLogin(true)
        let retried = model.errorText == nil && model.isOn(.overlayReady) && fake.registerCount == 3
        results.append(("loginErrorShown", approvalGone && failed && errorShots && retried))

        // Người dùng gỡ mục ở Cài đặt hệ thống, rồi quay lại app: Cài đặt đọc lại, cả hai lựa chọn tắt.
        try? fake.unregister()
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try? await Task.sleep(for: .milliseconds(300))
        results.append(("removedLoginItemClearsFlags", !settings.overlayReadyAtLogin && !settings.openWindowAtLogin
            && !model.isOn(.overlayReady)))
        _ = await scroll(false)
        fake.reset()
        model.refresh()
    }

    /// Pha `login` (`INKNOTE_FAKE_LOGIN_LAUNCH=1`, chỉ "Sẵn sàng khi đăng nhập máy"): chạy nền, không cửa sổ, không
    /// nạp thư viện; lớp vẽ vẫn bật được; thoát không nạp thư viện; "Mở InkNote" mới nạp.
    private static func runLoginLaunch(manager: WindowManager, into results: inout [(String, Bool)]) async {
        ScreenOverlayController.suppressAlerts = true
        let visible = NSApp.windows.filter { $0.isVisible && !NSStringFromClass(type(of: $0)).contains("StatusBar") }
        results.append(("loginLaunchIsBackground", BackgroundMode.isActive && manager.windows.isEmpty && visible.isEmpty
            && !manager.isLibraryLoaded))

        let overlay = ScreenOverlayController.shared
        let envRoot = URL(fileURLWithPath: ProcessInfo.processInfo.environment[LibraryStore.libraryRootVariable] ?? "",
                          isDirectory: true)
        overlay.toggle()
        await overlay.openTask?.value
        try? await Task.sleep(for: .milliseconds(300))
        results.append(("overlayWorksWithoutLibrary", overlay.mode == .draw && !overlay.panels.isEmpty
            && overlay.panels.allSatisfy(\.isVisible)
            && FileManager.default.fileExists(atPath: envRoot.appendingPathComponent(ScreenOverlayStore.folderName).path)
            && !manager.isLibraryLoaded))
        overlay.request(.off)
        try? await Task.sleep(for: .milliseconds(300))

        results.append(("quitPathSkipsLibrary", manager.shouldTerminate() == .terminateNow && !manager.isLibraryLoaded))

        BackgroundMode.openInkNote()
        try? await Task.sleep(for: .milliseconds(500))
        results.append(("openFromMenuLoadsLibrary", !BackgroundMode.isActive && manager.windows.count == 1
            && manager.isLibraryLoaded))
    }

    /// Chạy nền: luật thoát, đóng cửa sổ cuối vào nền, menu thanh trạng thái, Cài đặt và mở lại từ nền.
    private static func runLifecycleChecks(manager: WindowManager, into results: inout [(String, Bool)]) async {
        let settings = AppSettingsStore.shared
        settings.keepRunningAfterLastWindowClosed = false
        settings.overlayReadyAtLogin = false
        let quitsByDefault = ScreenOverlayController.shared.isOn == false && AppDelegate.shouldQuitAfterLastWindowClosed()
        settings.keepRunningAfterLastWindowClosed = true
        let keepStays = !AppDelegate.shouldQuitAfterLastWindowClosed()
        settings.keepRunningAfterLastWindowClosed = false
        settings.overlayReadyAtLogin = true
        let readyStays = !AppDelegate.shouldQuitAfterLastWindowClosed()
        settings.overlayReadyAtLogin = false
        results.append(("lastWindowQuitsByDefault", quitsByDefault && keepStays && readyStays))

        settings.keepRunningAfterLastWindowClosed = true
        for c in manager.windows { c.window.performClose(nil) }
        try? await Task.sleep(for: .milliseconds(500))
        results.append(("closingLastWindowEntersBackground", BackgroundMode.isActive && manager.windows.isEmpty))

        let titles = ScreenOverlayStatusItem.items(mode: .off, hotKeyRegistered: true, target: nil).map(\.title)
        results.append(("statusMenuHasAppItems", ["Mở InkNote", "Cài đặt…", "Thoát InkNote"].allSatisfy(titles.contains)))

        BackgroundMode.openSettings()
        try? await Task.sleep(for: .milliseconds(500))
        let settingsWindow = manager.windows.first
        results.append(("settingsFromBackground", !BackgroundMode.isActive && manager.windows.count == 1
            && manager.isSettingsOpen && settingsWindow?.window.isVisible == true && settingsWindow?.strip.count == 1
            && settingsWindow?.selectedTab?.libraryPane == .settings))

        settingsWindow?.window.performClose(nil)
        try? await Task.sleep(for: .milliseconds(500))
        results.append(("settingsCloseReturnsToBackground", BackgroundMode.isActive && manager.windows.isEmpty))

        BackgroundMode.openInkNote()
        try? await Task.sleep(for: .milliseconds(500))
        results.append(("reopenLeavesBackground", !BackgroundMode.isActive && manager.windows.count == 1))
        settings.keepRunningAfterLastWindowClosed = false
    }

    private struct InjectedCopyFailure: LocalizedError {
        var errorDescription: String? { "Lỗi chép giả của probe." }
    }

    /// Đổi thư mục lưu sổ: chuyển lỗi giữ thư viện cũ; chuyển thành công giữ sổ, mở lại tab, lớp vẽ mở ở thư mục mới;
    /// đổi sang thư viện có sẵn. Mọi thư mục đích nằm trong `<thư mục kết quả>/moved-<UUID>`.
    private static func runFolderChecks(manager: WindowManager, controller: InkWindowController, tabA: TabModel,
                                        notebookA: UUID, outDir: URL, into results: inout [(String, Bool)]) async {
        WindowManager.suppressAlerts = true
        ScreenOverlayController.suppressAlerts = true
        let fm = FileManager.default
        func destination() -> URL? {
            let d = outDir.appendingPathComponent("moved-\(UUID().uuidString)", isDirectory: true).standardizedFileURL
            return LibraryStore.isUserLibrary(d) ? nil : d
        }
        func items(_ url: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }
        func hasUUIDFolder(_ url: URL) -> Bool { items(url).contains { UUID(uuidString: $0) != nil } }
        func waitForEditor(_ tab: TabModel) async {
            for _ in 0..<60 where tab.editor == nil { try? await Task.sleep(for: .milliseconds(100)) }
        }
        guard let d1 = destination(), let d2 = destination(), let d3 = destination() else {
            results.append(("folderDestinations", false)); return
        }
        let library = manager.library
        let oldRoot = library.root

        // Chép lỗi ngay mục đầu: trả false, vẫn thư mục cũ, đích không có mục nào, báo "Không chuyển được thư viện".
        manager.makeMover = { LibraryMover(copy: { _, _ in throw InjectedCopyFailure() }) }
        let failed = await manager.applyLibraryChange(.moveTo(d1), sheetParent: nil, confirm: false)
        manager.makeMover = { LibraryMover() }
        results.append(("failedMoveKeepsOldRoot", !failed && library.root == oldRoot && items(d1).isEmpty
            && manager.lastAlertText?.hasPrefix("Không chuyển được thư viện") == true))
        await waitForEditor(tabA)

        // Chuyển thành công khi lớp vẽ đang bật.
        let overlay = ScreenOverlayController.shared
        overlay.toggle()
        await overlay.openTask?.value
        try? await Task.sleep(for: .milliseconds(300))
        let overlayWasOn = overlay.isOn && overlay.editor != nil
        let idsBefore = Set(library.notebooks.map(\.id))
        let moved = await manager.applyLibraryChange(.moveTo(d2), sheetParent: nil, confirm: false)
        let firstTab = controller.orderedTabs.first
        if let firstTab { await waitForEditor(firstTab) }
        let reopened = firstTab?.editor.map { $0.id == notebookA && $0.folder.path.hasPrefix(d2.path + "/") } ?? false
        results.append(("folderMoveKeepsNotebooks", overlayWasOn && moved && library.root == d2
            && Set(library.notebooks.map(\.id)) == idsBefore && !idsBefore.isEmpty
            && !hasUUIDFolder(oldRoot) && reopened && AppSettingsStore.shared.libraryPath == d2.path))

        // Lớp vẽ đã tắt hẳn; bật lại thì mở ở thư mục mới.
        let offAfterMove = !overlay.isOn && overlay.editor == nil
        overlay.toggle()
        await overlay.openTask?.value
        try? await Task.sleep(for: .milliseconds(300))
        let overlayFolder = ScreenOverlayStore.folderName
        results.append(("overlayFollowsNewRoot", offAfterMove && overlay.isOn
            && overlay.editor?.folder.path.hasPrefix(d2.path + "/") == true
            && fm.fileExists(atPath: d2.appendingPathComponent(overlayFolder).path)
            && !fm.fileExists(atPath: oldRoot.appendingPathComponent(overlayFolder).path)))
        overlay.request(.off)
        try? await Task.sleep(for: .milliseconds(200))

        // Đổi sang thư viện có sẵn: thư viện dùng sổ của d3, d2 giữ nguyên.
        let other = LibraryStore(root: d3, moveToTrash: false)
        guard (try? other.createNotebook(title: "Probe D3", style: .blank, size: .a4Portrait, paperColor: .white)) != nil else {
            results.append(("switchToExistingLibrary", false)); return
        }
        let d2Before = items(d2)
        let switched = await manager.applyLibraryChange(.switchTo(d3), sheetParent: nil, confirm: false)
        results.append(("switchToExistingLibrary", switched && library.root == d3
            && Set(library.notebooks.map(\.id)) == Set(other.notebooks.map(\.id))
            && items(d2) == d2Before && hasUUIDFolder(d2)))

        // Bật lớp vẽ giữa lúc chép (bộ chép chậm): lớp vẽ vẫn tắt, thư mục cũ không có `.screen-overlay`; chuyển xong
        // thì bật được, ở thư mục mới.
        guard let d4 = destination() else { results.append(("overlayBlockedDuringMove", false)); return }
        let rootBefore = library.root
        manager.makeMover = {
            LibraryMover(copy: { from, to in
                Thread.sleep(forTimeInterval: 0.4)
                try FileManager.default.copyItem(at: from, to: to)
            })
        }
        let change = Task { await manager.applyLibraryChange(.moveTo(d4), sheetParent: nil, confirm: false) }
        try? await Task.sleep(for: .milliseconds(150))
        let midMove = manager.isChangingLibrary
        overlay.toggle()
        let noOpenMidMove = overlay.openTask == nil && overlay.editor == nil
        let movedSlowly = await change.value
        manager.makeMover = { LibraryMover() }
        let stayedOff = !overlay.isOn && overlay.editor == nil
            && !fm.fileExists(atPath: rootBefore.appendingPathComponent(overlayFolder).path)
            && !fm.fileExists(atPath: d4.appendingPathComponent(overlayFolder).path)
        overlay.toggle()
        await overlay.openTask?.value
        try? await Task.sleep(for: .milliseconds(300))
        results.append(("overlayBlockedDuringMove", midMove && noOpenMidMove && movedSlowly && stayedOff
            && library.root == d4 && overlay.isOn
            && overlay.editor?.folder.path.hasPrefix(d4.path + "/") == true
            && fm.fileExists(atPath: d4.appendingPathComponent(overlayFolder).path)
            && !fm.fileExists(atPath: rootBefore.appendingPathComponent(overlayFolder).path)))
        overlay.request(.off)
        try? await Task.sleep(for: .milliseconds(200))
    }

    private static func largestScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var best = view as? NSScrollView
        for sub in view.subviews {
            if let found = largestScrollView(in: sub),
               (found.documentView?.bounds.height ?? 0) > (best?.documentView?.bounds.height ?? 0) { best = found }
        }
        return best
    }

    private static func key(_ chars: String, code: UInt16, mods: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods,
                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }

    private static func savePNG(_ image: CGImage, to url: URL) {
        let rep = NSBitmapImageRep(cgImage: image)
        if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: url) }
    }

    private static func write(_ text: String, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}
#endif
