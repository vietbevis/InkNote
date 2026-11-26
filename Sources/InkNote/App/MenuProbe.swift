#if DEBUG
import AppKit
import InkNoteCore

/// Chỉ trong bản debug: `INKNOTE_MENU_PROBE=1` in mọi mục của menu chính (`MENU <menu> | <tên> | <phím>`),
/// gửi một ⌘N giả qua `NSApp.mainMenu.performKeyEquivalent`, in `PROBE cmdN handled=… sheet=…` rồi thoát.
@MainActor
enum MenuProbe {
    static let variable = "INKNOTE_MENU_PROBE"

    static func runIfRequested(manager: WindowManager) {
        guard ProcessInfo.processInfo.environment[variable] == "1" else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard let menu = NSApp.mainMenu else {
                emit("PROBE no main menu")
                NSApp.terminate(nil)
                return
            }
            for top in menu.items { dump(top.submenu, path: top.title) }
            let window = manager.front?.window
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window?.windowNumber ?? 0, context: nil,
                                         characters: "n", charactersIgnoringModifiers: "n",
                                         isARepeat: false, keyCode: 45)
            let handled = event.map { menu.performKeyEquivalent(with: $0) } ?? false
            try? await Task.sleep(for: .milliseconds(300))
            emit("PROBE cmdN handled=\(handled) sheet=\(manager.activeTab?.showNewNotebookSheet ?? false)")
            // Đóng sheet trước khi thoát (`NSApp.terminate` vẫn chạy khi còn sheet AppKit, nhưng sheet SwiftUI chưa kiểm).
            manager.activeTab?.showNewNotebookSheet = false
            try? await Task.sleep(for: .milliseconds(500))
            NSApp.terminate(nil)
        }
    }

    private static func dump(_ menu: NSMenu?, path: String) {
        guard let menu else { return }
        for item in menu.items where !item.isSeparatorItem {
            emit("MENU \(path) | \(item.title) | \(shortcut(of: item))")
            if let sub = item.submenu { dump(sub, path: "\(path) > \(item.title)") }
        }
    }

    private static func shortcut(of item: NSMenuItem) -> String {
        guard !item.keyEquivalent.isEmpty else { return "" }
        let m = item.keyEquivalentModifierMask
        var s = ""
        if m.contains(.control) { s += "⌃" }
        if m.contains(.option) { s += "⌥" }
        if m.contains(.shift) { s += "⇧" }
        if m.contains(.command) { s += "⌘" }
        return s + item.keyEquivalent
    }

    private static func emit(_ line: String) {
        print(line)
        fflush(stdout)
    }
}
#endif
