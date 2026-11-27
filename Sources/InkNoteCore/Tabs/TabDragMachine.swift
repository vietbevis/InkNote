import CoreGraphics
import Foundation

/// Pure state machine for dragging a tab in one press: reorder within the source bar, tear out into a floating
/// window, attach to any window's bar (the source bar included) and keep reordering there, detach again, and so on
/// until release (the tab stays where it is) or cancel (the tab goes back to where it started).
public struct TabDragMachine: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle, pressed(start: CGPoint), reordering(index: Int)
        /// Torn out: the tab rides in a floating window under the pointer.
        case floating
        /// The tab is in `window`'s bar for real, at `index`.
        case attached(window: UUID, index: Int)
    }

    public struct BarHit: Equatable, Sendable {
        public var window: UUID
        public var index: Int
        public init(window: UUID, index: Int) {
            self.window = window
            self.index = index
        }
    }

    public enum Effect: Equatable, Sendable {
        /// Reorder within the bar holding the tab (the source bar, or the attached bar).
        case reorder(index: Int)
        /// Tear out of the source bar into a floating window.
        case detach
        /// Move the tab out of the floating window into `window`'s bar at `index`, selected.
        case attach(window: UUID, index: Int)
        /// Move the tab out of `window`'s bar back into the floating window.
        case detachFrom(window: UUID)
        case commitReorder(index: Int), commitFloating, commitAttached(window: UUID, index: Int)
        /// Put the tab back in `originWindow` at `originIndex`.
        case restore(originWindow: UUID, originIndex: Int)
    }

    public let tab: UUID, sourceWindow: UUID, originIndex: Int, singleTab: Bool, canLeaveWindow: Bool
    public private(set) var phase: Phase

    public init(tab: UUID, sourceWindow: UUID, originIndex: Int, singleTab: Bool, canLeaveWindow: Bool,
                start: CGPoint) {
        self.tab = tab
        self.sourceWindow = sourceWindow
        self.originIndex = originIndex
        self.singleTab = singleTab
        self.canLeaveWindow = canLeaveWindow
        phase = .pressed(start: start)
    }

    /// `barIndex`: insertion index in the bar holding the tab (the source bar before tear-out, the attached bar while
    /// `.attached`). `outsideBar`: TabBarGeometry.isOutsideBar for that bar.
    /// `hit`: the bar under the cursor of the topmost InkNote window (never the floating window, never full screen);
    /// used only while `.floating`.
    public mutating func move(to point: CGPoint, barIndex: Int, outsideBar: Bool, hit: BarHit?) -> [Effect] {
        switch phase {
        case .idle:
            return []
        case .pressed(let start):
            guard hypot(point.x - start.x, point.y - start.y) > TabBarGeometry.dragStartDistance else { return [] }
            if singleTab {
                guard canLeaveWindow else { return [] }
                phase = .floating
                return [.detach]
            }
            return reorder(to: barIndex, from: nil, outsideBar: outsideBar)
        case .reordering(let index):
            return reorder(to: barIndex, from: index, outsideBar: outsideBar)
        case .floating:
            guard let hit else { return [] }
            phase = .attached(window: hit.window, index: hit.index)
            return [.attach(window: hit.window, index: hit.index)]
        case .attached(let window, let index):
            if outsideBar {
                phase = .floating
                return [.detachFrom(window: window)]
            }
            guard barIndex != index else { return [] }
            phase = .attached(window: window, index: barIndex)
            return [.reorder(index: barIndex)]
        }
    }

    private mutating func reorder(to barIndex: Int, from current: Int?, outsideBar: Bool) -> [Effect] {
        if outsideBar && canLeaveWindow {
            phase = .floating
            return [.detach]
        }
        guard barIndex != current else { return [] }
        phase = .reordering(index: barIndex)
        return [.reorder(index: barIndex)]
    }

    public mutating func release() -> [Effect] {
        defer { phase = .idle }
        switch phase {
        case .reordering(let index): return [.commitReorder(index: index)]
        case .floating: return [.commitFloating]
        case .attached(let window, let index): return [.commitAttached(window: window, index: index)]
        case .pressed, .idle: return []
        }
    }

    /// Any phase that moved the tab → back to where it started. A press that never moved has nothing to undo.
    public mutating func cancel() -> [Effect] {
        defer { phase = .idle }
        switch phase {
        case .reordering, .floating, .attached: return [.restore(originWindow: sourceWindow, originIndex: originIndex)]
        case .pressed, .idle: return []
        }
    }
}
