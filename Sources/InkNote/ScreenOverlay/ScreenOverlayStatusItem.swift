import AppKit
import InkNoteCore

/// Mục trên thanh menu: bật / tắt lớp vẽ, chọn Vẽ hay Dùng máy. Menu dựng lại mỗi lần mở nên luôn khớp chế độ.
@MainActor
final class ScreenOverlayStatusItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let hotKeyRegistered: Bool
    private var controller: ScreenOverlayController { .shared }

    init(hotKeyRegistered: Bool) {
        self.hotKeyRegistered = hotKeyRegistered
        super.init()
        item.button?.image = NSImage(systemSymbolName: "pencil.and.scribble", accessibilityDescription: "Vẽ trên màn hình")
        item.button?.toolTip = "Vẽ trên màn hình"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        rebuild(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild(menu) }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        for i in Self.items(mode: controller.mode, hotKeyRegistered: hotKeyRegistered, target: self,
                            toggleBlocked: controller.isBlockedByLibraryChange) { menu.addItem(i) }
    }

    /// Các mục menu theo chế độ lớp vẽ, rồi mục của app (mở InkNote, Cài đặt, Thoát).
    static func items(mode: ScreenOverlayMode, hotKeyRegistered: Bool, target: AnyObject?,
                      toggleBlocked: Bool = false) -> [NSMenuItem] {
        func action(_ title: String, _ selector: Selector) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            i.target = target
            return i
        }
        func disabled(_ title: String) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            i.isEnabled = false
            return i
        }
        var items: [NSMenuItem] = []
        let toggleTitle = mode == .off ? "Bật vẽ trên màn hình" : "Tắt vẽ trên màn hình"
        // Đang đổi thư mục lưu sổ: không bật được (mục không có action thì luôn mờ).
        items.append(toggleBlocked ? disabled(toggleTitle) : action(toggleTitle, #selector(toggleOn)))
        let draw = action("Vẽ", #selector(selectDraw))
        draw.state = mode == .draw ? .on : .off
        draw.isEnabled = mode != .off
        let use = action("Dùng máy", #selector(selectUseComputer))
        use.state = mode == .useComputer ? .on : .off
        use.isEnabled = mode != .off
        items.append(draw)
        items.append(use)
        items.append(.separator())
        items.append(disabled("Phím tắt: \(ScreenOverlayHotKey.display)"))
        if !hotKeyRegistered { items.append(disabled(ScreenOverlayHotKey.registrationFailedMessage)) }
        items.append(.separator())
        let open = NSMenuItem(title: "Mở InkNote", action: #selector(openInkNote), keyEquivalent: "")
        open.target = target
        let settings = NSMenuItem(title: "Cài đặt…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = target
        items.append(open)
        items.append(settings)
        items.append(.separator())
        items.append(NSMenuItem(title: "Thoát InkNote", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        return items
    }

    @objc private func openInkNote() { BackgroundMode.openInkNote() }
    @objc private func openSettings() { BackgroundMode.openSettings() }
    @objc private func toggleOn() { controller.request(controller.isOn ? .off : .draw) }
    @objc private func selectDraw() { controller.request(.draw) }
    @objc private func selectUseComputer() { controller.request(.useComputer) }
}
