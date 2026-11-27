import AppKit
import InkNoteCore
import SwiftUI

/// Tab đang kéo trong thanh của cửa sổ nguồn. `leftX`: mép trái tab theo toạ độ khung nhìn dải tab (x = 0 ở đầu khung
/// nhìn, đã trừ độ cuộn), `targetIndex`: chỗ tab sẽ nằm khi thả.
struct TabDragVisual: Equatable {
    var tab: UUID
    var leftX: CGFloat
    var targetIndex: Int
}

/// Theo dõi chuột khi kéo một tab: bấm vào tab → `begin` ghi điểm nắm trong tab và gắn monitor sự kiện cục bộ; mỗi
/// sự kiện đưa qua `TabDragMachine` rồi thực hiện các hiệu ứng nó trả, liền một lượt bấm như Chrome: đổi thứ tự trong
/// thanh của cửa sổ nguồn, tách tab ra một cửa sổ chạy theo con trỏ (cửa sổ 1 tab: chính cửa sổ đó chạy theo), rê vào
/// thanh tab của cửa sổ nào (kể cả cửa sổ nguồn) thì tab vào hẳn cửa sổ đó (được chọn, cửa sổ chạy theo ẩn) và đổi
/// thứ tự tiếp ở đó, rê ra thì tab về cửa sổ chạy theo (cửa sổ vừa rời chọn lại tab cũ); thả → tab ở yên chỗ đang
/// nằm, Esc → tab về chỗ cũ trong cửa sổ nguồn. Tab chuyển cửa sổ bằng `takeTab`/`insertTab`: view của tab (cả
/// editor và bảng sổ đang mở) đi theo, không dựng lại.
@MainActor
final class TabDragController {
    private var machine: TabDragMachine?
    /// Giữ mạnh suốt lượt kéo (cửa sổ nguồn đóng giữa chừng vẫn còn để huỷ/thả xử lý cửa sổ chạy theo); `finish` nhả.
    private var source: InkWindowController?
    /// Điểm nắm: x tính từ mép trái tab, y tính từ đỉnh cửa sổ xuống (như `TabBarGeometry.floatingWindowOrigin`).
    private var grab: CGPoint = .zero
    /// Dải tab nguồn lúc bấm (chỉ số tab kéo, số tab, tab chọn); đổi dưới tay trước khi tách (tab bị đóng, ⌘T, ⇧⌘[…)
    /// → huỷ kéo.
    private var startIndex = 0
    private var startCount = 0
    private var startSelected: UUID?
    /// Cửa sổ chạy theo con trỏ sau khi tách (cửa sổ mới, hoặc chính `source` khi nó chỉ có 1 tab). Lúc tab nằm trong
    /// thanh của cửa sổ khác (`attached`), nó ẩn (trong suốt) và không có tab. Nó hiện nội dung thật của tab (dời cửa
    /// sổ là việc của WindowServer, không vẽ lại nội dung) và được đánh dấu `isDragFloating` (tab vào nó hiện đủ rộng
    /// ngay, không mọc từ 0).
    private var floating: InkWindowController? {
        didSet {
            guard floating !== oldValue else { return }
            oldValue?.isDragFloating = false
            floating?.isDragFloating = true
        }
    }
    /// Khung ban đầu của cửa sổ 1 tab đang chạy theo (Esc → về đây).
    private var originalFrame: NSRect = .zero
    /// Cửa sổ đang giữ tab sau khi tab rê vào thanh của nó, và tab nó chọn trước đó (rê ra → chọn lại).
    private var attached: InkWindowController?
    private var attachedPreviousSelection: UUID?
    private var monitor: Any?
    /// App mất active giữa lúc kéo (chuyển app, ⌘Tab…) → huỷ như Esc.
    private var resignObserver: NSObjectProtocol?

    var isActive: Bool { machine != nil }
    /// Monitor sự kiện còn gắn (chỉ khi đang kéo).
    var isMonitoring: Bool { monitor != nil }

    private var animation: Animation? { Theme.animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }

    func begin(tab: TabModel, in source: InkWindowController, event: NSEvent) {
        source.tabSearch.isOpen = false   // Tìm tab đóng khi bấm tab (kéo có thể đổi / đóng cửa sổ của nó)
        if isActive { cancel() }
        guard let index = source.strip.index(of: tab.id) else { return }
        let p = screenPoint(of: event)
        let frame = source.window.frame
        let g = source.tabBarGeometry
        let tabLeft = g.slotX(index) - g.clampedOffset(source.scrollOffset)
        grab = CGPoint(x: p.x - frame.minX - g.leadingInset - tabLeft, y: frame.maxY - p.y)
        startIndex = index
        startCount = source.strip.count
        startSelected = source.strip.selected
        self.source = source
        TabMouseView.suppressToolTips = true   // tooltip tên tab không hiện đè lên cửa sổ chạy theo
        let singleTab = source.strip.count == 1
        machine = TabDragMachine(tab: tab.id, sourceWindow: source.id, originIndex: index, singleTab: singleTab,
                                 canLeaveWindow: !tab.isBusy && !(singleTab && source.isFullScreen), start: p)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            let swallow = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return swallow ? nil : event
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.isActive == true { self?.cancel() } }
        }
    }

    /// `true` = nuốt sự kiện.
    private func handle(_ event: NSEvent) -> Bool {
        guard let tab = machine?.tab, let source, isIntact(tab: tab, source: source) else {
            cancel()
            return false
        }
        // Mất cú nhả chuột (lượt kéo còn treo): một cú bấm mới, hoặc phím bấm khi nút trái không còn giữ → huỷ như Esc,
        // sự kiện đi tiếp bình thường. (Không xét trên `leftMouseDragged`: đã có sự kiện kéo là nút đang giữ.)
        if event.type == .leftMouseDown || (event.type == .keyDown && NSEvent.pressedMouseButtons & 1 == 0) {
            cancel()
            return event.type == .keyDown && event.keyCode == 53
        }
        switch event.type {
        case .leftMouseDragged:
            move(to: screenPoint(of: event), tab: tab, source: source)
            return true
        case .leftMouseUp:
            apply(machine?.release() ?? [])
            finish()
            return false
        case .keyDown where event.keyCode == 53:   // Esc
            cancel()
            return true
        default:
            return false
        }
    }

    /// Trước khi tách: dải tab nguồn còn như lúc bấm. Tab đang nằm trong thanh cửa sổ khác: cửa sổ đó còn mở và còn
    /// giữ tab. Đang chạy theo: cửa sổ chạy theo còn mở và còn giữ tab.
    private func isIntact(tab: UUID, source: InkWindowController) -> Bool {
        if case .attached = machine?.phase {
            guard let attached else { return false }
            return isOpen(attached) && attached.tabs[tab] != nil
        }
        if let floating { return isOpen(floating) && floating.tabs[tab] != nil }
        return source.strip.index(of: tab) == startIndex && source.strip.count == startCount
            && source.strip.selected == startSelected
    }

    private func move(to p: CGPoint, tab: UUID, source: InkWindowController) {
        if case .floating = machine?.phase {
            guard let floating else { return }
            let hit = source.manager.barHit(at: p, grab: grab, excluding: floating)
            apply(machine?.move(to: p, barIndex: 0, outsideBar: true, hit: hit) ?? [], cursor: p)
            if case .floating = machine?.phase { placeFloating(at: p) }
            return
        }
        // Tab nằm trong một thanh: thanh nguồn (chưa tách) hoặc thanh nó vừa vào.
        let bar = attached ?? source
        let g = bar.tabBarGeometry
        let frame = bar.window.frame
        let left = p.x - frame.minX - g.leadingInset - grab.x
        let offset = g.clampedOffset(bar.scrollOffset)
        let index = g.insertionIndex(centerX: left + g.tabWidth / 2, scrollOffset: offset)
        // Rời thanh theo chiều dọc hoặc sang ngang (quá mép cửa sổ): tách, rồi có thể vào thanh khác cùng lượt kéo.
        let outside = TabBarGeometry.isOutsideBar(cursorY: p.y, barMinY: frame.maxY - TabBarGeometry.height,
                                                  barMaxY: frame.maxY)
            || TabBarGeometry.isOutsideBarSideways(cursorX: p.x, barMinX: frame.minX, barMaxX: frame.maxX)
        apply(machine?.move(to: p, barIndex: index, outsideBar: outside, hit: nil) ?? [], cursor: p)
        if case .floating = machine?.phase {   // vừa tách
            placeFloating(at: p)
            return
        }
        // Tab bám theo con trỏ (không hoạt ảnh), giữ trong khung nhìn, không che ＋ (tối đa chỗ của tab cuối).
        if var visual = bar.dragVisual {
            let maxLeft = max(0, min(g.viewportWidth - g.tabWidth, g.slotX(bar.strip.count - 1) - offset))
            visual.leftX = min(max(left, 0), maxLeft)
            if bar.dragVisual != visual { bar.dragVisual = visual }
        }
    }

    private func apply(_ effects: [TabDragMachine.Effect], cursor: CGPoint? = nil) {
        guard let tab = machine?.tab, let source else { return }
        for effect in effects {
            switch effect {
            case .reorder(let index):
                let bar = attached ?? source
                // Lần đầu (bắt đầu kéo): bỏ giữ bề rộng tab; tab đang ở đúng chỗ của nó, `move` đặt `leftX` theo con
                // trỏ ngay sau đó.
                if bar.dragVisual == nil { bar.unfreezeTabWidth() }
                var visual = bar.dragVisual ?? TabDragVisual(tab: tab, leftX: Self.viewportX(of: tab, in: bar),
                                                             targetIndex: index)
                visual.targetIndex = index
                bar.dragVisual = visual
            case .commitReorder(let index):
                withAnimation(animation) {
                    source.moveTab(tab, to: index)
                    source.dragVisual = nil
                }
            case .detach:
                if let cursor { detach(tab, from: source, cursor: cursor) }
            case .attach(let window, let index):
                if let cursor { attach(tab, to: window, at: index, cursor: cursor) }
            case .detachFrom:
                if let cursor { detachFromAttached(tab, cursor: cursor) }
            case .commitFloating:
                if let floating { land(floating) }
            case .commitAttached(_, let index):
                commitAttached(tab, at: index)
            case .restore(_, let originIndex):
                restore(tab, at: originIndex)
            }
        }
    }

    /// Tách khỏi thanh nguồn: cửa sổ ≥ 2 tab → gỡ tab (cửa sổ nguồn chọn tab bên cạnh, các tab khác khép chỗ trống),
    /// mở cửa sổ mới cùng kích thước (nguồn toàn màn hình → cửa sổ thường cỡ chuẩn, kẹp trong màn hình) hiện nội dung
    /// thật của tab (view chuyển sang, không dựng lại, không chụp ảnh), đặt tab dưới con trỏ đúng độ lệch lúc bấm, không
    /// thành cửa sổ chính (menu vẫn nhắm cửa sổ nguồn tới khi thả). Cửa sổ 1 tab → chính nó chạy theo.
    private func detach(_ tab: UUID, from source: InkWindowController, cursor: CGPoint) {
        source.unfreezeTabWidth()
        if source.strip.count == 1 {
            source.dragVisual = nil
            originalFrame = source.window.frame
            floating = source
            return
        }
        guard let moved = takeDragged(tab, from: source) else { return }
        let visible = (source.window.screen ?? NSScreen.main)?.visibleFrame.size ?? source.window.frame.size
        let size = TabBarGeometry.floatingWindowSize(source: source.window.frame.size,
                                                     sourceIsFullScreen: source.isFullScreen,
                                                     standard: WindowManager.standardWindowSize, visible: visible)
        floating = source.manager.newWindow(tabs: [moved], frame: NSRect(origin: floatingOrigin(cursor, size: size), size: size),
                                            activate: false)
    }

    /// Gỡ tab đang kéo khỏi thanh `bar`: trước tiên đặt nó vào chỗ thả trên dải (chỗ trống nó để lại nằm đúng chỗ tab
    /// đang hiện), gỡ khi `dragVisual` còn đó (`TabBarMotion` ẩn bóng của nó ngay: tab đã nằm dưới con trỏ, chỉ chỗ
    /// trống khép lại), rồi bỏ `dragVisual`.
    private func takeDragged(_ tab: UUID, from bar: InkWindowController) -> TabModel? {
        if let target = bar.dragVisual?.targetIndex { bar.moveTab(tab, to: target) }
        let moved = bar.takeTab(tab)
        bar.dragVisual = nil
        return moved
    }

    /// Rê vào thanh của cửa sổ `window`: tab rời cửa sổ chạy theo (ẩn đi) vào hẳn cửa sổ đó ở chỗ `index`, được chọn
    /// (hiện nội dung của nó, view chuyển sang, không dựng lại), bám theo con trỏ; các tab khác trượt nhường chỗ.
    private func attach(_ tab: UUID, to window: UUID, at index: Int, cursor: CGPoint) {
        guard let floating, let w = floating.manager.windows.first(where: { $0.id == window }), w !== floating,
              let moved = floating.takeTab(tab) else { return }
        attached = w
        attachedPreviousSelection = w.strip.selected
        w.unfreezeTabWidth()
        let g = w.tabBarGeometry(barWidth: w.tabBarWidth, slots: w.strip.count + 1)
        let left = cursor.x - w.window.frame.minX - g.leadingInset - grab.x
        let maxLeft = max(0, min(g.viewportWidth - g.tabWidth, g.slotX(w.strip.count) - g.clampedOffset(w.scrollOffset)))
        withAnimation(animation) {
            // `dragVisual` trước `insertTab`: `TabBarMotion` thấy tab vào là tab đang kéo, hiện đủ rộng ngay.
            w.dragVisual = TabDragVisual(tab: tab, leftX: min(max(left, 0), maxLeft), targetIndex: index)
            w.insertTab(moved, at: index, select: false)
        }
        // Chọn ngoài hoạt ảnh: đổi tab chọn luôn tức thì (tab vừa bỏ chọn không trượt nút ✕ qua tên).
        w.select(tab)
        floating.window.alphaValue = 0
        w.window.orderFront(nil)
    }

    /// Rê ra khỏi thanh của cửa sổ đang giữ tab: tab về cửa sổ chạy theo (hiện lại dưới con trỏ, đủ rộng ngay, với
    /// nội dung thật của tab), cửa sổ vừa rời chọn lại tab nó chọn trước khi tab vào, các tab khác khép chỗ trống.
    private func detachFromAttached(_ tab: UUID, cursor: CGPoint) {
        guard let w = attached else { return }
        if let previous = attachedPreviousSelection, w.tabs[previous] != nil { w.select(previous) }
        attached = nil
        attachedPreviousSelection = nil
        guard let moved = takeDragged(tab, from: w) else { return }
        if let floating, isOpen(floating) {
            floating.insertTab(moved, at: 0)
            floating.window.alphaValue = 1
            placeFloating(at: cursor)
            // `attach` đưa `w` lên trước: đưa cửa sổ chạy theo lên lại, không thì tab nằm sau `w` khi con trỏ còn trên `w`.
            floating.window.orderFront(nil)
        } else {
            // Cửa sổ chạy theo đã đóng giữa chừng: mở cửa sổ mới như khi tách.
            let size = w.window.frame.size
            floating = w.manager.newWindow(tabs: [moved], frame: NSRect(origin: floatingOrigin(cursor, size: size), size: size),
                                           activate: false)
        }
    }

    /// Gốc khung cửa sổ chạy theo cỡ `size` để tab của nó (chỗ 0) nằm dưới con trỏ đúng độ lệch lúc bấm.
    private func floatingOrigin(_ cursor: CGPoint, size: CGSize) -> CGPoint {
        let inset = TabBarGeometry.leadingInset(isFullScreen: false, trafficLightInset: Theme.Chrome.trafficLightInset)
        return TabBarGeometry.floatingWindowOrigin(cursor: cursor, grabInTab: grab, tabMinXInWindow: inset, windowSize: size)
    }

    /// Cửa sổ chạy theo: tab của nó (chỗ 0) nằm dưới con trỏ đúng độ lệch lúc bấm.
    private func placeFloating(at cursor: CGPoint) {
        guard let floating else { return }
        let origin = TabBarGeometry.floatingWindowOrigin(cursor: cursor, grabInTab: grab,
                                                         tabMinXInWindow: floating.tabBarGeometry.leadingInset,
                                                         windowSize: floating.window.frame.size)
        if floating.window.frame.origin != origin { floating.window.setFrameOrigin(origin) }
    }

    /// Thả ngoài mọi thanh tab: cửa sổ chạy theo thành cửa sổ bình thường (nội dung thật của tab đã hiện suốt lúc kéo).
    private func land(_ floating: InkWindowController) {
        guard isOpen(floating) else { return }
        floating.window.alphaValue = 1
        floating.window.makeKeyAndOrderFront(nil)
    }

    /// Thả khi tab đang nằm trong thanh một cửa sổ: tab trượt vào chỗ thả, cửa sổ đó lên trước, cửa sổ chạy theo (đã
    /// hết tab) đóng lặng lẽ.
    private func commitAttached(_ tab: UUID, at index: Int) {
        guard let w = attached else { return }
        withAnimation(animation) {
            w.moveTab(tab, to: index)
            w.dragVisual = nil
        }
        w.window.makeKeyAndOrderFront(nil)
        closeFloating()
    }

    /// Cửa sổ chạy theo không còn giữ tab kéo: hết tab → đóng lặng lẽ; còn tab (⌘T trong lúc kéo cửa sổ 1 tab) → hiện
    /// lại như khi thả.
    private func closeFloating() {
        guard let floating, isOpen(floating) else { return }
        if floating.strip.count > 0 { land(floating) } else { floating.closeWithoutSaving() }
    }

    /// Esc: tab về chỗ `index` trong cửa sổ nguồn và cửa sổ nguồn chọn lại tab nó chọn lúc bấm. Chưa tách → tab trượt
    /// về chỗ cũ. Cửa sổ 1 tab → về khung cũ. Tab đang nằm trong thanh cửa sổ khác → cửa sổ đó chọn lại tab cũ. Cửa sổ
    /// chạy theo đóng lặng lẽ. Cửa sổ nguồn đã đóng giữa chừng → tab ở yên chỗ đang nằm (cửa sổ chạy theo ở lại như khi
    /// thả).
    private func restore(_ tab: UUID, at index: Int) {
        guard let source else { return }
        guard let floating else {
            withAnimation(animation) { source.dragVisual = nil }
            return
        }
        guard isOpen(source) else {
            if attached != nil { commitAttached(tab, at: attached?.dragVisual?.targetIndex ?? 0) } else { land(floating) }
            return
        }
        if let w = attached, w === source {
            withAnimation(animation) {
                source.moveTab(tab, to: index)
                source.dragVisual = nil
            }
            if let startSelected { source.select(startSelected) }
            closeFloating()
            return
        }
        let moved: TabModel?
        if let w = attached {
            if let previous = attachedPreviousSelection, w.tabs[previous] != nil { w.select(previous) }
            moved = takeDragged(tab, from: w)
        } else {
            moved = floating === source ? nil : floating.takeTab(tab)
        }
        if floating === source {
            if let moved { source.insertTab(moved, at: 0) }
            source.window.setFrame(originalFrame, display: true)
            source.window.alphaValue = 1
        } else {
            if let moved { source.insertTab(moved, at: index) }
            if let startSelected { source.select(startSelected) }
            closeFloating()
        }
    }

    /// Huỷ kéo đang chạy (Esc, hoặc dải tab đổi dưới tay): tab về chỗ cũ.
    private func cancel() {
        apply(machine?.cancel() ?? [])
        finish()
    }

    private func finish() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        TabMouseView.suppressToolTips = false
        for bar in [source, attached] { if let bar, bar.dragVisual != nil { bar.dragVisual = nil } }
        machine = nil
        source = nil
        floating = nil
        attached = nil
        attachedPreviousSelection = nil
    }

    private func isOpen(_ c: InkWindowController) -> Bool {
        c.manager.windows.contains { $0 === c }
    }

    private static func viewportX(of tab: UUID, in source: InkWindowController) -> CGFloat {
        let g = source.tabBarGeometry
        return g.slotX(source.strip.index(of: tab) ?? 0) - g.clampedOffset(source.scrollOffset)
    }

    /// Toạ độ màn hình của sự kiện. Sự kiện của cửa sổ đang chạy theo con trỏ, hoặc bất kỳ sự kiện gắn cửa sổ nào khi
    /// tab đang chạy theo con trỏ → `NSEvent.mouseLocation` (đổi `locationInWindow` theo khung đã dời sau sự kiện trước
    /// sẽ lệch, kéo giật; sau một khung hình bị trễ, cửa sổ tới thẳng chỗ con trỏ hiện tại thay vì đi lại các điểm cũ).
    /// Sự kiện của cửa sổ khác → đổi theo cửa sổ đó. Sự kiện không gắn cửa sổ (`windowNumber` 0, sự kiện tổng hợp) đã ở
    /// toạ độ màn hình.
    private func screenPoint(of event: NSEvent) -> CGPoint {
        guard let window = event.window else { return event.locationInWindow }
        if let floating, window === floating.window { return NSEvent.mouseLocation }
        if case .floating = machine?.phase { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }
}
