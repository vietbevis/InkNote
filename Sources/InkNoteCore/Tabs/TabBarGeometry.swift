import CoreGraphics

/// Pure layout math for the custom tab bar: tab widths, overflow, insertion
/// index, scroll reveal, tear-out threshold and drag slot remapping.
public struct TabBarGeometry: Equatable, Sendable {
    public static let height: CGFloat = 36
    public static let tabTopInset: CGFloat = 6
    public static let minTabWidth: CGFloat = 120, maxTabWidth: CGFloat = 220
    public static let plusButtonWidth: CGFloat = 32, trailingPadding: CGFloat = 8
    /// Slot of the ⌄ tab search button at the end of the leading inset: its `searchChipSize` chip with
    /// `searchChipSpacing` on each side (to the traffic lights and to the first tab).
    public static let searchChipSize: CGFloat = 26, searchChipSpacing: CGFloat = 8
    public static let searchButtonWidth: CGFloat = searchChipSize + 2 * searchChipSpacing
    public static let fullScreenLeadingInset: CGFloat = 12
    public static let dragStartDistance: CGFloat = 4, detachDistance: CGFloat = 24

    public let slots: Int, leadingInset: CGFloat
    public let tabWidth: CGFloat, overflows: Bool
    /// Visible width for tabs + plus button: the whole bar after the leading inset and trailing padding.
    public let viewportWidth: CGFloat
    /// `slots * tabWidth + plusButtonWidth`.
    public let contentWidth: CGFloat
    /// True when `frozenTabWidth` was applied (it fit without overflow); false when the normal width is used.
    public let isFrozen: Bool

    /// `frozenTabWidth` pins `tabWidth` (e.g. while the cursor is still in the bar after closing a tab) as long as
    /// `slots * frozen + plusButtonWidth` fits the available width; otherwise it is ignored.
    public init(barWidth: CGFloat, leadingInset: CGFloat, slots: Int, frozenTabWidth: CGFloat? = nil) {
        let slots = max(0, slots)
        self.slots = slots
        self.leadingInset = leadingInset
        let avail = max(0, barWidth - leadingInset - Self.trailingPadding)
        let fit = slots == 0 ? Self.maxTabWidth : (avail - Self.plusButtonWidth) / CGFloat(slots)
        let over = slots > 0 && fit < Self.minTabWidth
        if let frozen = frozenTabWidth, frozen > 0, CGFloat(slots) * frozen + Self.plusButtonWidth <= avail {
            isFrozen = true
            overflows = false
            tabWidth = frozen
        } else {
            isFrozen = false
            overflows = over
            tabWidth = over ? Self.minTabWidth : min(fit, Self.maxTabWidth)
        }
        viewportWidth = avail
        contentWidth = CGFloat(slots) * tabWidth + Self.plusButtonWidth
    }

    /// (isFullScreen ? fullScreenLeadingInset : trafficLightInset) + searchButtonWidth. The ⌄ button fills the last
    /// `searchButtonWidth` points of the inset, so its chip sits `searchChipSpacing` after the traffic lights
    /// (`trafficLightInset` = where they end) and before the first tab; full screen: the slot starts 12 pt from the edge.
    public static func leadingInset(isFullScreen: Bool, trafficLightInset: CGFloat) -> CGFloat {
        (isFullScreen ? fullScreenLeadingInset : trafficLightInset) + searchButtonWidth
    }

    /// x of each tab's leading edge given per-tab width factors (1 = full `tabWidth`, 0 = collapsed), in order.
    public func xPositions(widthFactors: [CGFloat]) -> [CGFloat] {
        var x: CGFloat = 0
        return widthFactors.map { factor in
            defer { x += factor * tabWidth }
            return x
        }
    }

    /// Total width of tabs with these factors plus `plusButtonWidth` (where ＋ and the strip's end are).
    public func contentWidth(widthFactors: [CGFloat]) -> CGFloat {
        widthFactors.reduce(0) { $0 + $1 * tabWidth } + Self.plusButtonWidth
    }

    public func slotX(_ index: Int) -> CGFloat { CGFloat(index) * tabWidth }

    public func insertionIndex(centerX: CGFloat, scrollOffset: CGFloat) -> Int {
        guard slots > 0 else { return 0 }
        let raw = ((centerX + scrollOffset) / tabWidth).rounded(.down)
        return Int(min(max(raw, 0), CGFloat(slots - 1)))
    }

    public func clampedOffset(_ offset: CGFloat) -> CGFloat {
        min(max(offset, 0), max(0, contentWidth - viewportWidth))
    }

    public func revealOffset(for index: Int, current: CGFloat) -> CGFloat {
        let x = slotX(index)
        let target: CGFloat
        if x < current {
            target = x
        } else if x + tabWidth > current + viewportWidth {
            target = x + tabWidth - viewportWidth
        } else {
            target = current
        }
        return clampedOffset(target)
    }

    /// Screen coordinates, y up.
    public static func isOutsideBar(cursorY: CGFloat, barMinY: CGFloat, barMaxY: CGFloat) -> Bool {
        cursorY < barMinY - detachDistance || cursorY > barMaxY + detachDistance
    }

    /// Sideways counterpart of `isOutsideBar`: the bar spans the window's x-range `barMinX...barMaxX`. A floating tab
    /// joins a bar only inside that range, so a tab that just joined is not detached by the next move.
    /// Screen coordinates.
    public static func isOutsideBarSideways(cursorX: CGFloat, barMinX: CGFloat, barMaxX: CGFloat) -> Bool {
        cursorX < barMinX - detachDistance || cursorX > barMaxX + detachDistance
    }

    /// A floating tab joins a bar as soon as its own band (the floating window's top `height`; the window top is
    /// `grabY` above the cursor) overlaps the bar, so the floating window's traffic lights never draw over the bar's
    /// tabs. Never where `isOutsideBar` holds, so a tab that just joined is not detached by the next move.
    /// Screen coordinates, y up.
    public static func floatingTabJoinsBar(cursorY: CGFloat, grabY: CGFloat, barMinY: CGFloat, barMaxY: CGFloat) -> Bool {
        let top = cursorY + grabY
        return top > barMinY && top - height < barMaxY
            && !isOutsideBar(cursorY: cursorY, barMinY: barMinY, barMaxY: barMaxY)
    }

    /// `grabInTab.y` is measured down from the window top.
    public static func floatingWindowOrigin(cursor: CGPoint, grabInTab: CGPoint, tabMinXInWindow: CGFloat,
                                            windowSize: CGSize) -> CGPoint {
        CGPoint(x: cursor.x - tabMinXInWindow - grabInTab.x,
                y: cursor.y + grabInTab.y - windowSize.height)
    }

    /// Size of the window a tab is torn out into: the source size, except from a full-screen source, where it is the
    /// standard window size clamped to the screen's visible area (the new window is a normal window).
    public static func floatingWindowSize(source: CGSize, sourceIsFullScreen: Bool, standard: CGSize,
                                          visible: CGSize) -> CGSize {
        guard sourceIsFullScreen else { return source }
        return CGSize(width: min(standard.width, visible.width), height: min(standard.height, visible.height))
    }

    /// Slot shown for tab `index` (not the dragged one) while `dragged` heads for `target`.
    public static func displaySlot(index i: Int, dragged d: Int, target t: Int) -> Int {
        if d < t && d < i && i <= t { return i - 1 }
        if t < d && t <= i && i < d { return i + 1 }
        return i
    }

    public static func gapSlot(index: Int, gap: Int?) -> Int {
        if let gap, index >= gap { return index + 1 }
        return index
    }
}
