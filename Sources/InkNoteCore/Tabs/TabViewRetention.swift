import Foundation

/// Pure policy deciding which background tab views to discard.
public struct TabViewRetention: Equatable, Sendable {
    public static let defaultIdleLimit: TimeInterval = 600
    public static let defaultMaxLiveViews = 6

    public struct Entry: Equatable, Sendable {
        public var id: UUID
        /// Selected in its window (any window, minimized or floating included).
        public var isSelected: Bool
        /// Editor importing/exporting: kept like a selected tab.
        public var isBusy: Bool
        /// Last select or deselect of this tab.
        public var lastViewed: Date

        public init(id: UUID, isSelected: Bool, isBusy: Bool = false, lastViewed: Date) {
            self.id = id
            self.isSelected = isSelected
            self.isBusy = isBusy
            self.lastViewed = lastViewed
        }
    }

    public var idleLimit: TimeInterval
    public var maxLiveViews: Int

    public init(idleLimit: TimeInterval = defaultIdleLimit, maxLiveViews: Int = defaultMaxLiveViews) {
        self.idleLimit = idleLimit
        self.maxLiveViews = maxLiveViews
    }

    /// `live` = tabs holding a view. Idle background tabs (now − lastViewed ≥ idleLimit), then, while the remaining
    /// count (selected tabs included) > maxLiveViews, the least recently viewed background tabs. Oldest first; ties keep input order.
    public func discards(among live: [Entry], now: Date) -> [UUID] {
        let background = Self.oldestFirst(live)
        let idle = background.filter { now.timeIntervalSince($0.lastViewed) >= idleLimit }
        var result = idle.map(\.id)
        let idleIDs = Set(result)
        var remaining = live.count - idle.count
        for entry in background where !idleIDs.contains(entry.id) {
            guard remaining > maxLiveViews else { break }
            result.append(entry.id)
            remaining -= 1
        }
        return result
    }

    /// Every background (not selected, not busy) entry, oldest first.
    public func pressureDiscards(among live: [Entry]) -> [UUID] {
        Self.oldestFirst(live).map(\.id)
    }

    /// Earliest lastViewed + idleLimit over background entries; nil when there are none.
    public func nextCheck(among live: [Entry], now: Date) -> Date? {
        live.filter { !$0.isSelected && !$0.isBusy }
            .map(\.lastViewed).min()?
            .addingTimeInterval(idleLimit)
    }

    /// Background entries, oldest first; equal dates keep input order.
    private static func oldestFirst(_ live: [Entry]) -> [Entry] {
        live.enumerated()
            .filter { !$0.element.isSelected && !$0.element.isBusy }
            .sorted { ($0.element.lastViewed, $0.offset) < ($1.element.lastViewed, $1.offset) }
            .map(\.element)
    }
}
