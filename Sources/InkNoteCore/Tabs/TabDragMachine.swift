import CoreGraphics
import Foundation

/// Pure state machine for dragging a tab: press, reorder within the source
/// bar, and (added later) float out and merge into another window's bar.
public struct TabDragMachine: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle, pressed(start: CGPoint), reordering(index: Int)
        case floating, overBar(window: UUID, index: Int)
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
        case reorder(index: Int), detach, enterBar(window: UUID, index: Int), moveGap(index: Int), leaveBar(window: UUID)
        case commitReorder(index: Int), commitFloating, commitMerge(window: UUID, index: Int), cancel
    }

    public let tab: UUID, sourceWindow: UUID, singleTab: Bool, canLeaveWindow: Bool
    public private(set) var phase: Phase

    public init(tab: UUID, sourceWindow: UUID, singleTab: Bool, canLeaveWindow: Bool, start: CGPoint) {
        self.tab = tab
        self.sourceWindow = sourceWindow
        self.singleTab = singleTab
        self.canLeaveWindow = canLeaveWindow
        phase = .pressed(start: start)
    }

    /// `sourceIndex`: insertion index in the source bar. `outsideSourceBar`: TabBarGeometry.isOutsideBar for the source bar.
    /// `hit`: the bar under the cursor of the topmost other InkNote window (never the floating window, never full screen).
    public mutating func move(to point: CGPoint, sourceIndex: Int, outsideSourceBar: Bool, hit: BarHit?) -> [Effect] {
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
            return reorder(to: sourceIndex, from: nil, outsideSourceBar: outsideSourceBar)
        case .reordering(let index):
            return reorder(to: sourceIndex, from: index, outsideSourceBar: outsideSourceBar)
        case .floating:
            guard let hit else { return [] }
            phase = .overBar(window: hit.window, index: hit.index)
            return [.enterBar(window: hit.window, index: hit.index)]
        case .overBar(let window, let index):
            guard let hit else {
                phase = .floating
                return [.leaveBar(window: window)]
            }
            if hit.window == window {
                phase = .overBar(window: window, index: hit.index)
                return hit.index != index ? [.moveGap(index: hit.index)] : []
            }
            phase = .overBar(window: hit.window, index: hit.index)
            return [.leaveBar(window: window), .enterBar(window: hit.window, index: hit.index)]
        }
    }

    private mutating func reorder(to sourceIndex: Int, from current: Int?, outsideSourceBar: Bool) -> [Effect] {
        if outsideSourceBar && canLeaveWindow {
            phase = .floating
            return [.detach]
        }
        guard sourceIndex != current else { return [] }
        phase = .reordering(index: sourceIndex)
        return [.reorder(index: sourceIndex)]
    }

    public mutating func release() -> [Effect] {
        switch phase {
        case .reordering(let index):
            phase = .idle
            return [.commitReorder(index: index)]
        case .floating:
            phase = .idle
            return [.commitFloating]
        case .overBar(let window, let index):
            phase = .idle
            return [.commitMerge(window: window, index: index)]
        case .pressed:
            phase = .idle
            return []
        case .idle:
            return []
        }
    }

    public mutating func cancel() -> [Effect] {
        switch phase {
        case .reordering:
            phase = .idle
            return [.cancel]
        case .floating:
            phase = .idle
            return [.cancel]
        case .overBar(let window, _):
            phase = .idle
            return [.leaveBar(window: window), .cancel]
        case .pressed:
            phase = .idle
            return []
        case .idle:
            return []
        }
    }
}
