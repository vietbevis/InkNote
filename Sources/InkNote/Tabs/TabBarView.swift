import AppKit
import Combine
import InkNoteCore
import SwiftUI

/// Thanh tab tự vẽ (36 pt, hết chiều ngang cửa sổ, luôn hiện). Từ sau ra trước: vùng kéo cửa sổ (vùng trống, bấm
/// đúp theo hệ thống, cuộn dải tab) → nền chìm khoét hình tab đang chọn → các tab (đặt tuyệt đối, cắt theo khung
/// nhìn) + ＋ ngay sau tab cuối → ⌄ Tìm tab (`TabSearchButton`, cuối khoảng lề đầu thanh, ngay sau ba nút đèn giao
/// thông; tràn thì dải tab cuộn, không có menu riêng).
/// Vị trí của mọi thứ trong dải (tab, chỗ khoét, vạch ngăn, ＋) tính từ hệ số bề rộng của từng tab
/// (`TabBarMotion`, `TabBarGeometry.xPositions`), nên chúng chạy cùng một hoạt ảnh (`Theme.animation`): tab mới mọc
/// từ bề rộng 0, tab đóng co về 0 rồi mới mất, bề rộng giữ nguyên sau khi đóng bằng ✕ tới khi con trỏ rời thanh
/// (`InkWindowController.frozenTabWidth`). Khi kéo đổi thứ tự (`controller.dragVisual`), tab kéo bám theo con trỏ,
/// các tab khác trượt sang nhường chỗ; tab từ cửa sổ khác rê vào thanh cũng thế (nó vào hẳn dải tab, các tab khác
/// trượt mở chỗ cho nó), rê ra thì chỗ của nó khép lại.
struct TabBarView: View {
    @ObservedObject var controller: InkWindowController
    @StateObject private var motion: TabBarMotion
    @State private var hovered: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rowHeight = TabItemView.height
    private static let rowMidY = TabBarGeometry.tabTopInset + TabItemView.height / 2

    init(controller: InkWindowController) {
        self.controller = controller
        _motion = StateObject(wrappedValue: TabBarMotion(controller: controller))
    }

    var body: some View {
        GeometryReader { proxy in
            let g = geometry(width: proxy.size.width)
            bar(g)
                .onChange(of: controller.strip, initial: true) { reveal(g) }
                .onChange(of: proxy.size.width) {
                    controller.unfreezeTabWidth()
                    reveal(g)
                }
                .onChange(of: controller.isFullScreen) { reveal(g) }
                // Sau lượt cập nhật đã dựng xong bước đầu (kể cả các view con), mới chạy hoạt ảnh.
                .onChange(of: motion.settleRequest) { settleNextTurn() }
                // Dải đổi lúc thanh chưa cập nhật (vd. cửa sổ chưa hiện): bước hai chạy khi thanh hiện ra.
                .onAppear { settleNextTurn() }
        }
        .frame(height: TabBarGeometry.height)
    }

    private func settleNextTurn() {
        let animation = Theme.animation(reduceMotion)
        DispatchQueue.main.async { [motion] in motion.settle(animation: animation) }
    }

    /// Hình học đang hiện: số chỗ theo `motion` (đổi cùng hoạt ảnh, không theo dải tab ngay lập tức).
    private func geometry(width: CGFloat) -> TabBarGeometry {
        controller.tabBarGeometry(barWidth: width, slots: motion.slots)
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
        let offset = g.clampedOffset(controller.scrollOffset)
        let layout = StripLayout(geometry: g, offset: offset, entries: motion.entries, drag: controller.dragVisual)
        let selected = controller.strip.selected
        let selectedRect = selected.flatMap(layout.item).map {
            CGRect(x: g.leadingInset + layout.x(of: $0), y: TabBarGeometry.tabTopInset, width: $0.width,
                   height: Self.rowHeight)
        }
        let slide = Theme.animation(reduceMotion)
        return ZStack(alignment: .topLeading) {
            WindowDragArea(onScroll: { scroll(by: $0, g) })
            TabBarBackground(selectedRect: selectedRect, viewport: g.leadingInset...(g.leadingInset + g.viewportWidth))
                .tabAnimProbe(probeKey(nil), x: (selectedRect?.minX ?? 0) - g.leadingInset, tag: selected.map(probeKey),
                              forgetOnDisappear: false)
                // Đổi tab chọn: nhảy (không trượt) sang tab mới, kể cả khi lượt đó có hoạt ảnh (modifier trong cùng thắng).
                .animation(nil, value: selected)
                // …và là view mới: hoạt ảnh đang chạy của chỗ khoét cũ (vd. đang trượt theo tab sau khi đóng một tab)
                // không cộng tiếp vào vị trí mới, nên chỗ khoét không trượt lệch khỏi tab vừa chọn.
                .id(selected)
                .transition(.identity)
                // Như tab đang chọn: không hoạt ảnh khi nó bám con trỏ.
                .animation(selected != nil && selected == layout.dragged ? nil : slide, value: layout.dragTarget)
            strip(layout, selected: selected, slide: slide)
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
            // Sau vùng kéo đầu thanh, để vùng kéo không nuốt cú bấm.
            TabSearchButton(model: controller.tabSearch)
                .position(x: g.leadingInset - TabBarGeometry.searchButtonWidth / 2, y: controller.searchChipMidY)
        }
        .background { PointerExitTracker { controller.tabBarPointerExited() } }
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
    private func strip(_ layout: StripLayout, selected: UUID?, slide: Animation?) -> some View {
        // Chỗ đang hiện tab chọn / tab rê / tab kéo: vạch ngăn bên phải chỗ `k` ẩn khi chỗ `k` hoặc chỗ kế tiếp (bỏ
        // qua tab đang co) nằm trong đây.
        func emphasized(_ item: StripLayout.Item) -> Bool {
            let entry = item.entry
            return !entry.isGhost && (entry.id == selected || entry.id == hovered || entry.id == layout.dragged)
        }
        let items = layout.items
        return ZStack(alignment: .topLeading) {
            ForEach(items, id: \.id) { item in
                let entry = item.entry
                let x = layout.x(of: item)
                // Tab kéo bám con trỏ, không hoạt ảnh; tab khác trượt nhường chỗ khi chỗ thả đổi.
                tabView(entry, selected: entry.id == selected && !entry.isGhost, width: item.width, layout.geometry)
                    .offset(x: x, y: TabBarGeometry.tabTopInset)
                    .tabAnimProbe(probeKey(entry.id), x: x)
                    .animation(entry.id == layout.dragged ? nil : slide, value: layout.dragTarget)
                    // Tab chọn (cũng là tab đang kéo) vẽ sau cùng: nó xoá phần tab khác nằm dưới nó.
                    .zIndex(entry.id == selected ? 2 : 0)
                    // Tab rê vào thanh (thêm trong `withAnimation`) hiện ngay dưới con trỏ, không mờ dần vào.
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            ForEach(separators(items, emphasized: emphasized), id: \.id) { sep in
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(width: 1, height: 16)
                    .opacity(sep.opacity)
                    .offset(x: sep.x - layout.offset - 0.5, y: Self.rowMidY - 8)
                    .animation(slide, value: layout.dragTarget)
                    .allowsHitTesting(false)
                    .zIndex(1)
            }
            IconButton(symbol: "plus", size: 28, help: "Tab mới (⌘T)") {
                controller.newLibraryTab()
            }
            .frame(width: TabBarGeometry.plusButtonWidth, height: Self.rowHeight)
            .offset(x: layout.plusX, y: TabBarGeometry.tabTopInset)
            // Tab kéo vào / tới cuối dải: ＋ tới ngay sau nó, không trượt dưới tab kéo (tab chọn xoá phần nằm dưới nó).
            .animation(layout.draggedIsLast ? nil : slide, value: layout.dragTarget)
            .zIndex(1)
        }
        .compositingGroup()   // tab chọn chỉ xoá các tab trong dải, không xoá nền thanh bên dưới
    }

    /// Vạch ngăn ở mép phải mỗi mục (đi theo mục đó); ẩn cạnh mục được nhấn mạnh, mờ theo hệ số của tab đang mọc / co.
    private func separators(_ items: [StripLayout.Item],
                            emphasized: (StripLayout.Item) -> Bool) -> [Separator] {
        items.indices.map { k in
            let next = items[(k + 1)...].first { !$0.entry.isGhost }
            let hidden = emphasized(items[k]) || next.map(emphasized) == true
            return Separator(id: items[k].id, x: items[k].x + items[k].width, opacity: hidden ? 0 : items[k].factor)
        }
    }

    private struct Separator {
        let id: UUID
        let x: CGFloat
        let opacity: CGFloat
    }

    /// Tab đang co sau khi đóng / chuyển đi (`isGhost`): vẫn vẽ (mờ dần theo hệ số; tab bị kéo ra khỏi thanh thì ẩn
    /// ngay, vì nó đang nằm dưới con trỏ), không nhận chuột.
    @ViewBuilder
    private func tabView(_ entry: TabBarMotion.Entry, selected: Bool, width: CGFloat, _ g: TabBarGeometry) -> some View {
        let tab = entry.tab
        if entry.isGhost {
            TabItemView(tab: tab, selected: false, width: width, interactive: false, onClose: {},
                        mouse: Self.inertMouse)
                .opacity(entry.isTornOut ? 0 : entry.factor)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            TabItemView(tab: tab, selected: selected, width: width,
                        onClose: { controller.closeTabFromPointer(tab.id) },
                        mouse: mouse(for: tab, g))
        }
    }

    private static let inertMouse = TabMouseView(onPress: { _ in }, onMiddleClick: {}, onHover: { _ in },
                                                 onScroll: { _ in }, menu: { nil })

    /// Khoá của `TabAnimRecorder` (debug): tab `id`, hoặc chỗ khoét khi `nil`.
    private func probeKey(_ id: UUID?) -> String {
        "\(controller.id.uuidString):\(id?.uuidString ?? "cutout")"
    }

    private func mouse(for tab: TabModel, _ g: TabBarGeometry) -> TabMouseView {
        TabMouseView(onPress: { event in
                         controller.select(tab.id)
                         controller.manager.drag.begin(tab: tab, in: controller, event: event)
                     },
                     onMiddleClick: { controller.closeTabFromPointer(tab.id) },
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
}

/// Chỗ hiện của từng tab theo thứ tự trên dải, kể cả tab đang co (`isGhost`). Mỗi mục rộng `factor × tabWidth`; x
/// tính bằng `TabBarGeometry.xPositions` (toạ độ dải, chưa trừ độ cuộn). Đang kéo: tab kéo nằm ở chỗ thả
/// (`drag.targetIndex`, tính trên các tab thật) nhưng hiện ở `drag.leftX` (bám con trỏ).
private struct StripLayout {
    struct Item {
        let entry: TabBarMotion.Entry
        let x: CGFloat
        let width: CGFloat
        let factor: CGFloat
        var id: UUID { entry.id }
    }

    let geometry: TabBarGeometry
    let offset: CGFloat
    let items: [Item]
    let contentWidth: CGFloat
    let dragged: UUID?
    let dragTarget: Int?
    /// Tab đang kéo là tab thật cuối dải.
    let draggedIsLast: Bool
    /// x của ＋ theo toạ độ khung nhìn: ngay sau tab cuối, không bao giờ nằm dưới tab đang kéo.
    let plusX: CGFloat
    private let dragLeftX: CGFloat?

    init(geometry: TabBarGeometry, offset: CGFloat, entries: [TabBarMotion.Entry], drag: TabDragVisual?) {
        self.geometry = geometry
        self.offset = offset
        var list = entries
        if let drag, let d = list.firstIndex(where: { $0.id == drag.tab && !$0.isGhost }) {
            let entry = list.remove(at: d)
            list.insert(entry, at: Self.position(ofTab: drag.targetIndex, in: list))
            dragged = drag.tab
            dragTarget = drag.targetIndex
            dragLeftX = drag.leftX
        } else {
            dragged = nil
            dragTarget = nil
            dragLeftX = nil
        }
        let factors = list.map(\.factor)
        let xs = geometry.xPositions(widthFactors: factors)
        items = list.indices.map { Item(entry: list[$0], x: xs[$0], width: factors[$0] * geometry.tabWidth, factor: factors[$0]) }
        contentWidth = geometry.contentWidth(widthFactors: factors)
        draggedIsLast = dragged != nil && list.last(where: { !$0.isGhost })?.id == dragged
        var plus = contentWidth - TabBarGeometry.plusButtonWidth - offset
        if draggedIsLast, let dragLeftX { plus = max(plus, dragLeftX + geometry.tabWidth) }
        plusX = plus
    }

    /// Chỗ trong `list` của tab thật thứ `k` (tab đang co không tính); hết tab thật → cuối danh sách.
    private static func position(ofTab k: Int, in list: [TabBarMotion.Entry]) -> Int {
        var seen = 0
        for (i, entry) in list.enumerated() where !entry.isGhost {
            if seen == k { return i }
            seen += 1
        }
        return list.count
    }

    func item(_ id: UUID) -> Item? { items.first { $0.entry.id == id && !$0.entry.isGhost } }

    /// x của mục theo toạ độ khung nhìn (đã trừ độ cuộn); tab đang kéo: theo con trỏ.
    func x(of item: Item) -> CGFloat {
        if let dragLeftX, item.entry.id == dragged { return dragLeftX }
        return item.x - offset
    }
}

/// Hệ số bề rộng của từng tab trên thanh của một cửa sổ, để mọi thay đổi của dải tab thành hoạt ảnh. Theo dõi
/// `controller.$strip` (phát trước khi dải đổi, nên tab vừa gỡ vẫn còn trong `controller.tabs`), cập nhật ngay trong
/// cùng lượt vẽ mà không xê dịch gì: tab mới có hệ số 0, tab vừa gỡ thành "bóng" (`isGhost`) giữ hệ số 1, `slots`
/// (số chỗ để tính bề rộng tab) giữ nguyên. Sau khi lượt cập nhật view đó xong (`settle`), trong một `withAnimation`: tab mới lên 1,
/// bóng về 0, `slots` theo số tab thật, bỏ giữ bề rộng nếu có tab mới; hoạt ảnh xong thì bỏ bóng. Ngoại lệ là tab đang
/// kéo (`controller.dragVisual`): rê vào thanh thì hiện đủ rộng ngay dưới con trỏ (thêm chỗ ngay, `TabDragController`
/// chèn nó trong `withAnimation` nên các tab khác trượt mở chỗ), kéo ra khỏi thanh thì bóng của nó ẩn ngay
/// (`isTornOut`: tab đã nằm dưới con trỏ, chỉ chỗ của nó khép lại). Thanh của cửa sổ chạy theo con trỏ
/// (`isDragFloating`): tab vào hiện đủ rộng ngay, tab ra mất ngay, không có bóng.
@MainActor
final class TabBarMotion: ObservableObject {
    struct Entry {
        let tab: TabModel
        /// Hệ số bề rộng đích (0 hoặc 1); view nội suy từ giá trị cũ tới đây.
        var factor: CGFloat
        var isGhost: Bool
        /// Bóng của tab bị kéo ra khỏi thanh: không vẽ, chỉ chiếm chỗ đang co.
        var isTornOut = false
        /// Lượt `settle` bắt đầu co bóng này (bỏ bóng khi hoạt ảnh của lượt đó xong).
        var shrinkingSince: Int?
        var id: UUID { tab.id }
    }

    @Published private(set) var entries: [Entry]
    @Published private(set) var slots: Int
    /// Tăng khi có thay đổi chờ `settle`.
    @Published private(set) var settleRequest = 0
    private weak var controller: InkWindowController?
    private var watch: AnyCancellable?
    private var settleScheduled = false
    private var tabAdded = false
    private var generation = 0

    init(controller: InkWindowController) {
        self.controller = controller
        entries = controller.orderedTabs.map { Entry(tab: $0, factor: 1, isGhost: false) }
        slots = controller.strip.count
        watch = controller.$strip.dropFirst().sink { [weak self] strip in self?.stripWillChange(to: strip.ids) }
    }

    private func stripWillChange(to ids: [UUID]) {
        guard let controller else { return }
        let live = Set(ids)
        var kept: [UUID: Entry] = [:]
        // Bóng (cũ và mới) đi theo tab thật còn lại đứng trước nó (`nil` = đầu dải).
        var ghosts: [UUID?: [Entry]] = [:]
        var anchor: UUID?
        let floating = controller.isDragFloating
        for var entry in entries {
            if live.contains(entry.id) {
                entry.isGhost = false
                entry.isTornOut = false
                entry.shrinkingSince = nil
                kept[entry.id] = entry
                anchor = entry.id
            } else if !floating {
                if !entry.isGhost { entry.isTornOut = entry.id == controller.dragVisual?.tab }
                entry.isGhost = true
                ghosts[anchor, default: []].append(entry)
            }
        }
        var result = ghosts[nil] ?? []
        for id in ids {
            var entry = kept[id]
            if entry == nil, let tab = controller.tabs[id] {
                entry = Entry(tab: tab, factor: 0, isGhost: false)
                tabAdded = true
            }
            guard var entry else { continue }
            if entry.factor == 0 && (floating || id == controller.dragVisual?.tab) {
                entry.factor = 1
                if !floating { slots += 1 }
            }
            result.append(entry)
            result += ghosts[id] ?? []
        }
        entries = result
        if floating { slots = ids.count }
        scheduleSettle()
    }

    /// Xin `TabBarView` gọi `settle` khi lượt cập nhật view có thay đổi vừa rồi đã xong. Không gọi thẳng
    /// `DispatchQueue.main.async` từ đây: khối đó có thể chạy trước khi SwiftUI dựng lại, gộp hai bước làm một và mất
    /// điểm xuất phát của hoạt ảnh (tab mới hiện đủ rộng ngay, chỗ khoét tới đích trước tab của nó).
    private func scheduleSettle() {
        guard !settleScheduled else { return }
        settleScheduled = true
        settleRequest &+= 1
    }

    func settle(animation: Animation?) {
        guard settleScheduled else { return }
        settleScheduled = false
        let unfreeze = tabAdded
        tabAdded = false
        // Thay đổi không đụng tới bề rộng (vd. chỉ đổi tab đang chọn) thì không mở lượt mới: `withAnimation` không đổi gì
        // gọi `completion` ngay, và bóng đang co của lượt trước không được bỏ giữa chừng.
        let liveCount = entries.filter { !$0.isGhost }.count
        let changes = unfreeze || slots != liveCount
            || entries.contains { $0.factor != ($0.isGhost ? 0 : 1) || ($0.isGhost && $0.shrinkingSince == nil) }
        guard changes else { return }
        generation += 1
        let gen = generation
        withAnimation(animation, completionCriteria: .removed) {
            for i in entries.indices {
                entries[i].factor = entries[i].isGhost ? 0 : 1
                if entries[i].isGhost && entries[i].shrinkingSince == nil { entries[i].shrinkingSince = gen }
            }
            if slots != liveCount { slots = liveCount }
            if unfreeze { controller?.unfreezeTabWidth() }
        } completion: { [weak self] in
            self?.dropGhosts(of: gen)
        }
        if animation == nil { dropGhosts(of: gen) }
    }

    /// Bỏ đúng các bóng bắt đầu co ở lượt `gen` (hoạt ảnh của lượt đó vừa xong); bóng của lượt khác còn đang co.
    private func dropGhosts(of gen: Int) {
        let remaining = entries.filter { !$0.isGhost || $0.shrinkingSince != gen }
        if remaining.count != entries.count { entries = remaining }
    }
}

/// Báo khi con trỏ rời thanh tab (bỏ giữ bề rộng tab sau khi đóng bằng ✕). Không nhận chuột.
private struct PointerExitTracker: NSViewRepresentable {
    let onExit: () -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onExit = onExit
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) { view.onExit = onExit }

    final class TrackingView: NSView {
        var onExit: (() -> Void)?
        private var tracking: NSTrackingArea?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseExited(with event: NSEvent) { onExit?() }
    }
}

extension View {
    /// Debug: ghi x nội suy mỗi khung hình (`TabAnimRecorder`, cảnh `tabanim`). Bản release không gắn gì.
    func tabAnimProbe(_ key: String, x: CGFloat, tag: String? = nil, forgetOnDisappear: Bool = true) -> some View {
        #if DEBUG
        modifier(TabAnimProbe(key: key, x: x, tag: tag))
            .onDisappear { if forgetOnDisappear { TabAnimRecorder.forget(key) } }
        #else
        self
        #endif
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
