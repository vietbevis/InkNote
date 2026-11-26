import AppKit
import InkNoteCore
import SwiftUI

/// Thanh tab tự vẽ (36 pt, hết chiều ngang cửa sổ, luôn hiện). Từ sau ra trước: vùng kéo cửa sổ (vùng trống, bấm
/// đúp theo hệ thống, cuộn dải tab) → nền chìm khoét hình tab đang chọn → các tab (đặt tuyệt đối, cắt theo khung
/// nhìn) + ＋ ngay sau tab cuối → ⌄ (chỉ khi tràn). Khi kéo đổi thứ tự (`controller.dragVisual`), tab kéo bám theo
/// con trỏ, các tab khác trượt sang nhường chỗ (`SlotLayout`). Khi tab từ cửa sổ khác rê tới (`controller.gapIndex`),
/// thanh có thêm 1 chỗ trống ở chỗ chèn.
struct TabBarView: View {
    @ObservedObject var controller: InkWindowController
    @State private var hovered: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rowHeight = TabItemView.height
    private static let rowMidY = TabBarGeometry.tabTopInset + TabItemView.height / 2

    var body: some View {
        GeometryReader { proxy in
            let g = geometry(width: proxy.size.width)
            bar(g)
                .onChange(of: controller.strip, initial: true) { reveal(g) }
                .onChange(of: proxy.size.width) { reveal(g) }
                .onChange(of: controller.isFullScreen) { reveal(g) }
        }
        .frame(height: TabBarGeometry.height)
    }

    private func geometry(width: CGFloat) -> TabBarGeometry {
        controller.tabBarGeometry(barWidth: width)
    }

    private func reveal(_ g: TabBarGeometry) {
        guard let i = controller.strip.selectedIndex else { return }
        // Tab cuối đang chọn: cuộn hết cỡ để ＋ cũng hiện.
        let target = i == controller.strip.count - 1
            ? g.clampedOffset(.greatestFiniteMagnitude)
            : g.revealOffset(for: i, current: g.clampedOffset(controller.scrollOffset))
        if controller.scrollOffset != target { controller.scrollOffset = target }
    }

    private func scroll(by delta: CGFloat, _ g: TabBarGeometry) {
        let target = g.clampedOffset(g.clampedOffset(controller.scrollOffset) - delta)
        if controller.scrollOffset != target { controller.scrollOffset = target }
    }

    private func bar(_ g: TabBarGeometry) -> some View {
        let tabs = controller.orderedTabs
        let offset = g.clampedOffset(controller.scrollOffset)
        let selectedIndex = controller.strip.selectedIndex
        let layout = SlotLayout(geometry: g, offset: offset, drag: controller.dragVisual, gap: controller.gapIndex, tabs: tabs)
        let selectedRect = selectedIndex.map {
            CGRect(x: g.leadingInset + layout.x($0), y: TabBarGeometry.tabTopInset,
                   width: g.tabWidth, height: Self.rowHeight)
        }
        return ZStack(alignment: .topLeading) {
            WindowDragArea(onScroll: { scroll(by: $0, g) })
            TabBarBackground(selectedRect: selectedRect, viewport: g.leadingInset...(g.leadingInset + g.viewportWidth))
            strip(tabs, selectedIndex: selectedIndex, layout)
                .frame(width: g.viewportWidth, height: TabBarGeometry.height, alignment: .topLeading)
                .clipped()
                .mask { edgeFade(leading: offset > 0.5, trailing: offset < g.clampedOffset(.greatestFiniteMagnitude) - 0.5) }
                .offset(x: g.leadingInset)
            // Tab cuộn ra ngoài khung nhìn bị cắt hình nhưng vẫn nhận chuột: che hai bên bằng vùng kéo cửa sổ.
            WindowDragArea(onScroll: { scroll(by: $0, g) })
                .frame(width: g.leadingInset, height: TabBarGeometry.height)
            WindowDragArea(onScroll: { scroll(by: $0, g) })
                .frame(maxWidth: .infinity)
                .frame(height: TabBarGeometry.height)
                .padding(.leading, g.leadingInset + g.viewportWidth)
            if g.overflows {
                overflowMenu(tabs)
                    .position(x: g.leadingInset + g.viewportWidth + TabBarGeometry.overflowButtonWidth / 2,
                              y: Self.rowMidY)
            }
        }
    }

    /// Khi dải tab cuộn: mờ dần nhãn ở mép bị cắt thay vì cắt ngang chữ.
    private func edgeFade(leading: Bool, trailing: Bool) -> some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [leading ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 16)
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, trailing ? .clear : .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 16)
        }
    }

    /// Các tab, vạch ngăn và ＋, theo toạ độ của khung nhìn (x = 0 ở đầu dải tab).
    private func strip(_ tabs: [TabModel], selectedIndex: Int?, _ layout: SlotLayout) -> some View {
        let g = layout.geometry, offset = layout.offset
        // Chỗ (slot) đang hiện tab chọn / tab rê / tab kéo, và chỗ trống: vạch ngăn bên phải chỗ `k` ẩn khi chỗ `k`
        // hoặc `k + 1` nằm trong đây.
        var emphasized = Set(tabs.indices.filter { i in
            i == selectedIndex || tabs[i].id == hovered || i == layout.draggedIndex
        }.map(layout.slot))
        if let gap = layout.gap { emphasized.insert(gap) }
        // Tab khác trượt nhường chỗ khi chỗ thả đổi; tab kéo bám con trỏ, không hoạt ảnh.
        let slide = Theme.animation(reduceMotion)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { i, tab in
                TabItemView(tab: tab, selected: i == selectedIndex, width: g.tabWidth,
                            onClose: { controller.closeTab(tab.id) },
                            mouse: mouse(for: tab, g))
                    .offset(x: layout.x(i), y: TabBarGeometry.tabTopInset)
                    .animation(i == layout.draggedIndex ? nil : slide, value: layout.drag?.targetIndex)
                    .animation(slide, value: layout.gap)
                    // Tab chọn (cũng là tab đang kéo) vẽ sau cùng: nó xoá phần tab khác nằm dưới nó.
                    .zIndex(i == selectedIndex ? 2 : 0)
            }
            ForEach(0..<g.slots, id: \.self) { k in
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(width: 1, height: 16)
                    .opacity(emphasized.contains(k) || emphasized.contains(k + 1) ? 0 : 1)
                    .offset(x: g.slotX(k + 1) - offset - 0.5, y: Self.rowMidY - 8)
                    .allowsHitTesting(false)
                    .zIndex(1)
            }
            IconButton(symbol: "plus", size: 28, help: "Tab mới (⌘T)") {
                controller.newLibraryTab()
            }
            .frame(width: TabBarGeometry.plusButtonWidth, height: Self.rowHeight)
            .offset(x: g.slotX(g.slots) - offset, y: TabBarGeometry.tabTopInset)
            .animation(slide, value: layout.gap)
            .zIndex(1)
        }
        .compositingGroup()   // tab chọn chỉ xoá các tab trong dải, không xoá nền thanh bên dưới
    }

    private func mouse(for tab: TabModel, _ g: TabBarGeometry) -> TabMouseView {
        TabMouseView(onPress: { event in
                         controller.select(tab.id)
                         controller.manager.drag.begin(tab: tab, in: controller, event: event)
                     },
                     onMiddleClick: { controller.closeTab(tab.id) },
                     onHover: { inside in
                         if inside { hovered = tab.id } else if hovered == tab.id { hovered = nil }
                     },
                     onScroll: { scroll(by: $0, g) },
                     menu: { contextMenu(for: tab) })
    }

    private func contextMenu(for tab: TabModel) -> NSMenu {
        let strip = controller.strip
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ClosureMenuItem(title: "Đóng tab", enabled: !tab.isBusy) { [weak controller] in
            controller?.closeTabFromCommand(tab.id)
        })
        menu.addItem(ClosureMenuItem(title: "Đóng các tab khác", enabled: strip.count > 1) { [weak controller] in
            controller?.closeOtherTabs(tab.id)
        })
        menu.addItem(ClosureMenuItem(title: "Đóng các tab bên phải", enabled: !strip.ids(rightOf: tab.id).isEmpty) { [weak controller] in
            controller?.closeTabsRight(of: tab.id)
        })
        menu.addItem(ClosureMenuItem(title: "Chuyển sang cửa sổ mới", enabled: strip.count > 1 && !tab.isBusy) { [weak controller] in
            guard let controller else { return }
            controller.manager.moveTabToNewWindow(tab.id)
        })
        return menu
    }

    private func overflowMenu(_ tabs: [TabModel]) -> some View {
        IconMenu(symbol: "chevron.down", help: "Tất cả tab") {
            ForEach(tabs) { tab in
                OverflowMenuItem(tab: tab) { controller.select(tab.id) }
            }
        }
    }
}

/// Chỗ hiện của từng tab, theo toạ độ khung nhìn. Không kéo: tab `i` ở chỗ `i`. Đang kéo: tab kéo ở `drag.leftX`
/// (bám con trỏ), tab khác ở `TabBarGeometry.displaySlot` (dồn chỗ cho chỗ thả `drag.targetIndex`). Có chỗ trống
/// (`gap`, tab từ cửa sổ khác rê tới): tab từ chỗ trống trở đi lùi 1 chỗ (`TabBarGeometry.gapSlot`).
private struct SlotLayout {
    let geometry: TabBarGeometry
    let offset: CGFloat
    let drag: TabDragVisual?
    let draggedIndex: Int?
    let gap: Int?

    init(geometry: TabBarGeometry, offset: CGFloat, drag: TabDragVisual?, gap: Int?, tabs: [TabModel]) {
        self.geometry = geometry
        self.offset = offset
        self.gap = gap
        let index = drag.flatMap { d in tabs.firstIndex { $0.id == d.tab } }
        self.drag = index == nil ? nil : drag
        draggedIndex = index
    }

    func slot(_ i: Int) -> Int {
        guard let drag, let d = draggedIndex else { return TabBarGeometry.gapSlot(index: i, gap: gap) }
        return i == d ? drag.targetIndex : TabBarGeometry.displaySlot(index: i, dragged: d, target: drag.targetIndex)
    }

    func x(_ i: Int) -> CGFloat {
        if let drag, i == draggedIndex { return drag.leftX }
        return geometry.slotX(slot(i)) - offset
    }
}

/// Một mục của menu ⌄ (quan sát tab để tên và biểu tượng luôn đúng).
private struct OverflowMenuItem: View {
    @ObservedObject var tab: TabModel
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(tab.title, systemImage: tab.kind.symbol)
        }
    }
}

/// Mục menu AppKit chạy một closure (tự làm target của chính nó).
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, enabled: Bool, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        isEnabled = enabled
    }

    required init(coder: NSCoder) { fatalError("init(coder:) không dùng") }

    @objc private func run() { handler() }
}
