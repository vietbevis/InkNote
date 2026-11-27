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
/// sự kiện đưa qua `TabDragMachine` rồi thực hiện các hiệu ứng nó trả: đổi thứ tự trong thanh của cửa sổ nguồn, tách
/// tab ra một cửa sổ chạy theo con trỏ (cửa sổ 1 tab: chính cửa sổ đó chạy theo), gộp vào thanh tab của cửa sổ khác,
/// Esc huỷ. Tab chuyển cửa sổ bằng `takeTab`/`insertTab`: editor và bảng sổ đang mở không bị đụng tới.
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
    /// Cửa sổ chạy theo con trỏ sau khi tách (cửa sổ mới, hoặc chính `source` khi nó chỉ có 1 tab).
    private var floating: InkWindowController?
    /// Khung ban đầu của cửa sổ 1 tab đang chạy theo (Esc → về đây).
    private var originalFrame: NSRect = .zero
    /// Cửa sổ đang mở khoảng trống chờ tab thả vào.
    private weak var target: InkWindowController?
    private var monitor: Any?
    /// App mất active giữa lúc kéo (chuyển app, ⌘Tab…) → huỷ như Esc.
    private var resignObserver: NSObjectProtocol?

    var isActive: Bool { machine != nil }
    /// Monitor sự kiện còn gắn (chỉ khi đang kéo).
    var isMonitoring: Bool { monitor != nil }

    func begin(tab: TabModel, in source: InkWindowController, event: NSEvent) {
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
        let singleTab = source.strip.count == 1
        machine = TabDragMachine(tab: tab.id, sourceWindow: source.id, singleTab: singleTab,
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

    /// Trước khi tách: dải tab nguồn còn như lúc bấm. Sau khi tách: cửa sổ chạy theo còn mở và còn giữ tab.
    private func isIntact(tab: UUID, source: InkWindowController) -> Bool {
        if let floating { return isOpen(floating) && floating.tabs[tab] != nil }
        return source.strip.index(of: tab) == startIndex && source.strip.count == startCount
            && source.strip.selected == startSelected
    }

    private func move(to p: CGPoint, tab: UUID, source: InkWindowController) {
        switch machine?.phase {
        case .floating, .overBar:
            guard let floating else { return }
            var current: UUID?
            if case .overBar(let window, _) = machine?.phase { current = window }
            let hit = source.manager.barHit(at: p, excluding: floating, current: current)
            apply(machine?.move(to: p, sourceIndex: 0, outsideSourceBar: true, hit: hit) ?? [], cursor: p)
            placeFloating(at: p)
        default:
            let g = source.tabBarGeometry
            let frame = source.window.frame
            let left = p.x - frame.minX - g.leadingInset - grab.x
            let offset = g.clampedOffset(source.scrollOffset)
            let index = g.insertionIndex(centerX: left + g.tabWidth / 2, scrollOffset: offset)
            let outside = TabBarGeometry.isOutsideBar(cursorY: p.y, barMinY: frame.maxY - TabBarGeometry.height,
                                                      barMaxY: frame.maxY)
            apply(machine?.move(to: p, sourceIndex: index, outsideSourceBar: outside, hit: nil) ?? [], cursor: p)
            if floating != nil { placeFloating(at: p) }   // vừa tách
            // Tab bám theo con trỏ (không hoạt ảnh), giữ trong khung nhìn, không che ＋ (tối đa chỗ của tab cuối).
            if case .reordering = machine?.phase, var visual = source.dragVisual {
                let maxLeft = max(0, min(g.viewportWidth - g.tabWidth, g.slotX(source.strip.count - 1) - offset))
                visual.leftX = min(max(left, 0), maxLeft)
                if source.dragVisual != visual { source.dragVisual = visual }
            }
        }
    }

    private func apply(_ effects: [TabDragMachine.Effect], cursor: CGPoint? = nil) {
        guard let tab = machine?.tab, let source else { return }
        let animation = Theme.animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        for effect in effects {
            switch effect {
            case .reorder(let index):
                // Lần đầu (bắt đầu kéo): bỏ giữ bề rộng tab; tab đang ở đúng chỗ của nó, `move` đặt `leftX` theo con
                // trỏ ngay sau đó.
                if source.dragVisual == nil { source.unfreezeTabWidth() }
                var visual = source.dragVisual ?? TabDragVisual(tab: tab, leftX: Self.viewportX(of: tab, in: source),
                                                                targetIndex: index)
                visual.targetIndex = index
                source.dragVisual = visual
            case .commitReorder(let index):
                withAnimation(animation) {
                    source.moveTab(tab, to: index)
                    source.dragVisual = nil
                }
            case .detach:
                if let cursor { detach(tab, from: source, cursor: cursor) }
            case .enterBar(let window, let index):
                guard let w = source.manager.windows.first(where: { $0.id == window }) else { continue }
                floating?.window.alphaValue = 0
                target = w
                withAnimation(animation) { w.gapIndex = index }
            case .moveGap(let index):
                withAnimation(animation) { target?.gapIndex = index }
            case .leaveBar(let window):
                if let w = source.manager.windows.first(where: { $0.id == window }) {
                    withAnimation(animation) { w.gapIndex = nil }
                }
                target = nil
                floating?.window.alphaValue = 1
            case .commitFloating:
                if let floating { land(floating) }
            case .commitMerge(let window, let index):
                merge(tab, into: window, at: index)
            case .cancel:
                if floating == nil {
                    withAnimation(animation) { source.dragVisual = nil }
                } else {
                    restore(tab, to: source)
                }
            }
        }
    }

    /// Tách: cửa sổ ≥ 2 tab → chụp nội dung, gỡ tab (cửa sổ nguồn chọn tab bên cạnh), mở cửa sổ mới cùng kích thước
    /// (nguồn toàn màn hình → cửa sổ thường cỡ chuẩn, kẹp trong màn hình) hiện ảnh chụp, đặt tab dưới con trỏ đúng độ
    /// lệch lúc bấm, không thành cửa sổ chính (menu vẫn nhắm cửa sổ nguồn tới khi thả). Cửa sổ 1 tab → chính nó chạy
    /// theo.
    private func detach(_ tab: UUID, from source: InkWindowController, cursor: CGPoint) {
        source.dragVisual = nil
        source.unfreezeTabWidth()
        let snapshot = source.contentSnapshot()
        if source.strip.count == 1 {
            originalFrame = source.window.frame
            source.floatingSnapshot = snapshot
            floating = source
            return
        }
        guard let moved = source.takeTab(tab) else { return }
        let visible = (source.window.screen ?? NSScreen.main)?.visibleFrame.size ?? source.window.frame.size
        let size = TabBarGeometry.floatingWindowSize(source: source.window.frame.size,
                                                     sourceIsFullScreen: source.isFullScreen,
                                                     standard: WindowManager.standardWindowSize, visible: visible)
        let inset = TabBarGeometry.leadingInset(isFullScreen: false, trafficLightInset: Theme.Chrome.trafficLightInset)
        let origin = TabBarGeometry.floatingWindowOrigin(cursor: cursor, grabInTab: grab, tabMinXInWindow: inset,
                                                         windowSize: size)
        floating = source.manager.newWindow(tabs: [moved], frame: NSRect(origin: origin, size: size), activate: false,
                                            floatingSnapshot: snapshot)
    }

    /// Cửa sổ chạy theo: tab của nó (chỗ 0) nằm dưới con trỏ đúng độ lệch lúc bấm.
    private func placeFloating(at cursor: CGPoint) {
        guard let floating else { return }
        let origin = TabBarGeometry.floatingWindowOrigin(cursor: cursor, grabInTab: grab,
                                                         tabMinXInWindow: floating.tabBarGeometry.leadingInset,
                                                         windowSize: floating.window.frame.size)
        if floating.window.frame.origin != origin { floating.window.setFrameOrigin(origin) }
    }

    /// Thả ngoài mọi thanh tab: cửa sổ chạy theo thành cửa sổ bình thường, nội dung thật (view của tab, giữ suốt lúc
    /// kéo) hiện lại thay cho ảnh chụp, không dựng lại.
    private func land(_ floating: InkWindowController) {
        guard isOpen(floating) else { return }
        floating.window.alphaValue = 1
        floating.floatingSnapshot = nil
        floating.window.makeKeyAndOrderFront(nil)
    }

    /// Thả trên thanh tab đích: tab chèn vào khoảng trống (được chọn), cửa sổ đích lên trước, cửa sổ chạy theo (đã hết
    /// tab) đóng lặng lẽ.
    private func merge(_ tab: UUID, into window: UUID, at index: Int) {
        guard let floating, let source else { return }
        guard let w = source.manager.windows.first(where: { $0.id == window }), w !== floating,
              let moved = floating.takeTab(tab) else {
            land(floating)
            return
        }
        w.insertTab(moved, at: index)
        w.gapIndex = nil
        w.window.makeKeyAndOrderFront(nil)
        // ⌘T trong lúc kéo cửa sổ 1 tab có thể đã thêm tab vào cửa sổ chạy theo: còn tab thì hiện lại như khi thả.
        if floating.strip.count > 0 { land(floating) } else { floating.closeWithoutSaving() }
    }

    /// Esc sau khi tách: cửa sổ 1 tab về khung cũ; còn lại tab về chỗ cũ trong cửa sổ nguồn, cửa sổ chạy theo đóng
    /// lặng lẽ (cửa sổ nguồn đã đóng giữa chừng → cửa sổ chạy theo ở lại như khi thả).
    private func restore(_ tab: UUID, to source: InkWindowController) {
        guard let floating else { return }
        if floating === source {
            guard isOpen(floating) else { return }
            floating.window.setFrame(originalFrame, display: true)
            floating.window.alphaValue = 1
            floating.floatingSnapshot = nil
        } else if isOpen(source), let moved = floating.takeTab(tab) {
            source.insertTab(moved, at: startIndex)
            floating.closeWithoutSaving()
        } else {
            land(floating)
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
        if let source, source.dragVisual != nil { source.dragVisual = nil }
        if let target, target.gapIndex != nil { target.gapIndex = nil }
        machine = nil
        source = nil
        floating = nil
        target = nil
    }

    private func isOpen(_ c: InkWindowController) -> Bool {
        c.manager.windows.contains { $0 === c }
    }

    private static func viewportX(of tab: UUID, in source: InkWindowController) -> CGFloat {
        let g = source.tabBarGeometry
        return g.slotX(source.strip.index(of: tab) ?? 0) - g.clampedOffset(source.scrollOffset)
    }

    /// Toạ độ màn hình của sự kiện. Sự kiện của cửa sổ đang chạy theo con trỏ → `NSEvent.mouseLocation` (đổi
    /// `locationInWindow` theo khung đã dời sau sự kiện trước sẽ lệch, kéo giật). Sự kiện của cửa sổ khác → đổi theo
    /// cửa sổ đó (sự kiện tổng hợp cũng đúng). Sự kiện không gắn cửa sổ (`windowNumber` 0) đã ở toạ độ màn hình.
    private func screenPoint(of event: NSEvent) -> CGPoint {
        guard let window = event.window else { return event.locationInWindow }
        if let floating, window === floating.window { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }
}
