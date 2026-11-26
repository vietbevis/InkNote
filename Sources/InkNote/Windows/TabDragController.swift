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
/// sự kiện đưa qua `TabDragMachine` rồi thực hiện các hiệu ứng nó trả. Hiện chỉ đổi thứ tự trong thanh của cửa sổ
/// nguồn (kéo ra / gộp vào cửa sổ khác thêm sau, trên cùng đường sự kiện này).
@MainActor
final class TabDragController {
    private var machine: TabDragMachine?
    private weak var source: InkWindowController?
    /// Điểm nắm: x tính từ mép trái tab, y tính từ đỉnh cửa sổ xuống (như `TabBarGeometry.floatingWindowOrigin`).
    private var grab: CGPoint = .zero
    /// Chỉ số của tab lúc bấm; dải tab đổi dưới tay (tab bị đóng, thêm tab phía trước) → huỷ kéo.
    private var startIndex = 0
    private var monitor: Any?

    var isActive: Bool { machine != nil }

    func begin(tab: TabModel, in source: InkWindowController, event: NSEvent) {
        if isActive { cancel() }
        guard let index = source.strip.index(of: tab.id) else { return }
        let p = Self.screenPoint(of: event)
        let frame = source.window.frame
        let g = source.tabBarGeometry
        let tabLeft = g.slotX(index) - g.clampedOffset(source.scrollOffset)
        grab = CGPoint(x: p.x - frame.minX - g.leadingInset - tabLeft, y: frame.maxY - p.y)
        startIndex = index
        self.source = source
        machine = TabDragMachine(tab: tab.id, sourceWindow: source.id, singleTab: source.strip.count == 1,
                                 canLeaveWindow: !tab.isBusy, start: p)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            let swallow = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return swallow ? nil : event
        }
    }

    /// `true` = nuốt sự kiện.
    private func handle(_ event: NSEvent) -> Bool {
        guard let tab = machine?.tab, let source, source.strip.index(of: tab) == startIndex else {
            cancel()
            return false
        }
        switch event.type {
        case .leftMouseDragged:
            move(to: Self.screenPoint(of: event), in: source)
            return true
        case .leftMouseUp:
            apply(machine?.release() ?? [], in: source)
            finish()
            return false
        case .keyDown where event.keyCode == 53:   // Esc
            cancel()
            return true
        default:
            return false
        }
    }

    private func move(to p: CGPoint, in source: InkWindowController) {
        let g = source.tabBarGeometry
        let left = p.x - source.window.frame.minX - g.leadingInset - grab.x
        let index = g.insertionIndex(centerX: left + g.tabWidth / 2, scrollOffset: g.clampedOffset(source.scrollOffset))
        apply(machine?.move(to: p, sourceIndex: index, outsideSourceBar: false, hit: nil) ?? [], in: source)
        // Tab bám theo con trỏ (không hoạt ảnh), giữ trong khung nhìn.
        if case .reordering = machine?.phase, var visual = source.dragVisual {
            visual.leftX = min(max(left, 0), max(0, g.viewportWidth - g.tabWidth))
            if source.dragVisual != visual { source.dragVisual = visual }
        }
    }

    private func apply(_ effects: [TabDragMachine.Effect], in source: InkWindowController) {
        guard let tab = machine?.tab else { return }
        let animation = Theme.animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        for effect in effects {
            switch effect {
            case .reorder(let index):
                // Lần đầu: tab đang ở đúng chỗ của nó; `move` đặt `leftX` theo con trỏ ngay sau đó.
                var visual = source.dragVisual ?? TabDragVisual(tab: tab, leftX: Self.viewportX(of: tab, in: source),
                                                                targetIndex: index)
                visual.targetIndex = index
                source.dragVisual = visual
            case .commitReorder(let index):
                withAnimation(animation) {
                    source.moveTab(tab, to: index)
                    source.dragVisual = nil
                }
            case .cancel:
                withAnimation(animation) { source.dragVisual = nil }
            case .detach, .enterBar, .moveGap, .leaveBar, .commitFloating, .commitMerge:
                break   // kéo ra / gộp: chưa có (máy chưa phát vì `outsideSourceBar` = false, `hit` = nil)
            }
        }
    }

    /// Huỷ kéo đang chạy (Esc, hoặc dải tab đổi dưới tay): tab về chỗ cũ.
    private func cancel() {
        if let source { apply(machine?.cancel() ?? [], in: source) }
        finish()
    }

    private func finish() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let source, source.dragVisual != nil { source.dragVisual = nil }
        machine = nil
        source = nil
    }

    private static func viewportX(of tab: UUID, in source: InkWindowController) -> CGFloat {
        let g = source.tabBarGeometry
        return g.slotX(source.strip.index(of: tab) ?? 0) - g.clampedOffset(source.scrollOffset)
    }

    /// Toạ độ màn hình của sự kiện (không dùng `NSEvent.mouseLocation`, để sự kiện tổng hợp cũng đúng).
    private static func screenPoint(of event: NSEvent) -> CGPoint {
        event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? event.locationInWindow
    }
}
