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
        let mode = controller.mode
        let toggleTitle = mode == .off ? "Bật vẽ trên màn hình" : "Tắt vẽ trên màn hình"
        // Đang đổi thư mục lưu sổ: không bật được (mục không có action thì luôn mờ).
        menu.addItem(controller.isBlockedByLibraryChange ? disabled(toggleTitle) : action(toggleTitle, #selector(toggleOn)))
        let draw = action("Vẽ", #selector(selectDraw))
        draw.state = mode == .draw ? .on : .off
        draw.isEnabled = mode != .off
        let use = action("Dùng máy", #selector(selectUseComputer))
        use.state = mode == .useComputer ? .on : .off
        use.isEnabled = mode != .off
        menu.addItem(draw)
        menu.addItem(use)
        menu.addItem(.separator())
        menu.addItem(disabled("Phím tắt: \(ScreenOverlayHotKey.display)"))
        if !hotKeyRegistered {
            menu.addItem(disabled("Không đăng ký được phím tắt \(ScreenOverlayHotKey.display) — có thể ứng dụng khác đang dùng."))
        }
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        i.target = self
        return i
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    @objc private func toggleOn() { controller.request(controller.isOn ? .off : .draw) }
    @objc private func selectDraw() { controller.request(.draw) }
    @objc private func selectUseComputer() { controller.request(.useComputer) }
}
