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

    /// Gieo trạng thái trước khi app dựng cửa sổ (dành cho các pha sau); chưa có việc gì.
    static func seedIfRequested() {}

    static func runIfRequested(manager: WindowManager) {
        let env = ProcessInfo.processInfo.environment
        guard let raw = env[variable], !raw.isEmpty else { return }
        let out = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        let rootEnv = env[LibraryStore.libraryRootVariable] ?? ""
        guard !rootEnv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !LibraryStore.isUserLibrary(manager.library.root) else {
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

        // ⌘, qua menu chính: tab Cài đặt được chọn ở cửa sổ trước; ⌘, lần nữa vẫn chỉ một tab Cài đặt, không cửa sổ mới.
        let windowsBefore = NSApp.windows.count
        let handled = NSApp.mainMenu?.performKeyEquivalent(with: key(",", code: 43, mods: .command)) ?? false
        try? await Task.sleep(for: .milliseconds(500))
        let settingsTab = manager.settingsTab
        let selectedFirst = controller.selectedTab === settingsTab && settingsTab != nil
        _ = NSApp.mainMenu?.performKeyEquivalent(with: key(",", code: 43, mods: .command))
        try? await Task.sleep(for: .milliseconds(300))
        let count = manager.windows.flatMap(\.orderedTabs).filter(\.isSettings).count
        results.append(("settingsOpensWithCommand", handled && selectedFirst && count == 1
            && controller.selectedTab === settingsTab && NSApp.windows.count == windowsBefore))

        func shot(_ name: String) -> Bool {
            controller.window.contentView?.layoutSubtreeIfNeeded()
            controller.window.displayIfNeeded()
            guard let img = WindowImage.capture(windowNumber: controller.window.windowNumber) else { return false }
            savePNG(img, to: shots.appendingPathComponent(name))
            return !WindowImage.isBlank(img)
        }
        func show(_ section: SettingsPage.Section) async {
            SettingsPage.shared.section = section
            try? await Task.sleep(for: .milliseconds(450))
        }
        // Từng mục, sáng và tối.
        var appOK = true, overlayOK = true
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            await show(.app)
            appOK = shot("app-\(suffix).png") && appOK
            await show(.overlay)
            overlayOK = shot("overlay-\(suffix).png") && overlayOK
        }
        NSApp.appearance = nil
        await show(.app)
        _ = shot("app.png"); await show(.overlay); _ = shot("overlay.png"); await show(.app)
        results.append(("appTabRenders", appOK))
        results.append(("overlayTabRenders", overlayOK))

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

        // ⌘W khi tab Cài đặt đang chọn: tab Cài đặt biến mất, tab sổ A còn, cửa sổ còn mở.
        manager.showSettings()
        try? await Task.sleep(for: .milliseconds(400))
        let wasSelected = controller.selectedTab?.isSettings == true
        _ = NSApp.mainMenu?.performKeyEquivalent(with: key("w", code: 13, mods: .command))
        try? await Task.sleep(for: .milliseconds(500))
        results.append(("cmdWClosesSettings", wasSelected && !manager.isSettingsOpen
            && controller.tabs[tabA.id] != nil && manager.windows.contains { $0 === controller } && controller.window.isVisible))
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
