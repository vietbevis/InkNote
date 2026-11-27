import InkNoteCore
import SwiftUI

/// Nút ⌄ ở đầu thanh tab (ngay sau ba nút đèn giao thông) mở Tìm tab: một "chip" bo góc sáng hơn nền thanh tab, như
/// nút tìm tab của Chrome. View riêng quan sát `model`, nên gõ tìm chỉ vẽ lại popover, không vẽ lại thanh tab.
struct TabSearchButton: View {
    @ObservedObject var model: TabSearchModel

    var body: some View {
        Button { model.toggle() } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 12.5, weight: .medium))
        }
        .buttonStyle(TabSearchChipStyle(isOpen: model.isOpen))
        .help("Tìm tab (⇧⌘A)")
        .accessibilityLabel("Tìm tab (⇧⌘A)")
        .popover(isPresented: $model.isOpen, arrowEdge: .bottom) { TabSearchView(model: model) }
        #if DEBUG
        // Khung chip theo toạ độ cửa sổ (gốc trên-trái), cho `PROBE tabsearch-button` của cảnh `tabsearch`.
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { model.debugChipFrame = proxy.frame(in: .global) }
                    .onChange(of: proxy.frame(in: .global)) { _, frame in model.debugChipFrame = frame }
            }
        }
        #endif
    }
}

/// Chip của ⌄: nền `Theme.chrome` (như nền nội dung dưới tab đang chọn, sáng hơn `Theme.tabBar`), rê chuột thì sáng
/// thêm (`Theme.tabHover`), bấm / popover đang mở thì thêm một lớp `Theme.hover` (sáng: hơi chìm như nút đang nhấn,
/// tối: sáng hơn nữa).
private struct TabSearchChipStyle: ButtonStyle {
    let isOpen: Bool

    func makeBody(configuration: Configuration) -> some View {
        Chip(configuration: configuration, isOpen: isOpen)
    }

    private struct Chip: View {
        let configuration: Configuration
        let isOpen: Bool
        @State private var hovering = false

        private static let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)

        var body: some View {
            let size = TabBarGeometry.searchChipSize
            configuration.label
                .foregroundStyle(Theme.textPrimary)
                .frame(width: size, height: size)
                .background {
                    ZStack {
                        Self.shape.fill(Theme.chrome)
                        if hovering || isOpen || configuration.isPressed { Self.shape.fill(Theme.tabHover) }
                        if isOpen || configuration.isPressed { Self.shape.fill(Theme.hover) }
                    }
                }
                .contentShape(Self.shape)
                .onHover { hovering = $0 }
        }
    }
}

/// Nội dung popover Tìm tab: ô tìm (↑/↓ chọn hàng, Return mở, Esc đóng), "Tab đang mở" ở mọi cửa sổ (mới xem trước)
/// và "Đã đóng gần đây" (thu gọn được).
struct TabSearchView: View {
    @ObservedObject var model: TabSearchModel
    @FocusState private var fieldFocused: Bool
    @State private var hoveredRow: Int?

    private static let width: CGFloat = 360
    private static let maxListHeight: CGFloat = 420
    private static let rowHeight: CGFloat = 40
    private static let headerHeight: CGFloat = 28
    private static let emptyHeight: CGFloat = 52
    private static let listPadding: CGFloat = 6

    var body: some View {
        VStack(spacing: 0) {
            field
            Rectangle().fill(Theme.hairline).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    list.padding(.vertical, Self.listPadding)
                }
                .frame(height: min(Self.maxListHeight, listHeight))
                .onChange(of: model.highlight) { _, row in
                    if let row { proxy.scrollTo(row) }
                }
            }
        }
        .frame(width: Self.width)
        .background(Theme.surfaceElevated)
        .onAppear { fieldFocused = true }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.textSecondary)
            TextField("Tìm tab", text: $model.query)
                .textFieldStyle(.plain)
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.textPrimary)
                .focused($fieldFocused)
                .onKeyPress(.upArrow) { model.moveHighlight(-1); return .handled }
                .onKeyPress(.downArrow) { model.moveHighlight(1); return .handled }
                .onKeyPress(.return) { model.activateHighlighted(); return .handled }
            Text("⇧⌘A")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private var isEmptyResult: Bool {
        model.openRows.isEmpty && model.closedRows.isEmpty && !model.query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Chiều cao nội dung danh sách (popover không tự co theo `ScrollView`).
    private var listHeight: CGFloat {
        if isEmptyResult { return Self.emptyHeight + 2 * Self.listPadding }
        var h = 2 * Self.listPadding
        if !model.openRows.isEmpty { h += Self.headerHeight + CGFloat(model.openRows.count) * Self.rowHeight }
        if !model.closedRows.isEmpty {
            if !model.openRows.isEmpty { h += 1 }   // vạch ngăn giữa hai mục
            h += Self.headerHeight + (model.closedExpanded ? CGFloat(model.closedRows.count) * Self.rowHeight : 0)
        }
        return h
    }

    @ViewBuilder
    private var list: some View {
        if isEmptyResult {
            Text("Không có tab nào khớp")
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: Self.emptyHeight)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if !model.openRows.isEmpty {
                    header { Text("Tab đang mở") }
                    ForEach(Array(model.openRows.enumerated()), id: \.element.id) { index, item in
                        row(index, symbol: Self.symbol(item.kind), title: item.title,
                            subtitle: TabSearch.lastViewedLabel(item.lastViewed, now: Date()),
                            onClose: { model.close(openTab: item.id) }) {
                            model.activate(openTab: item.id)
                        }
                    }
                }
                if !model.closedRows.isEmpty {
                    if !model.openRows.isEmpty {
                        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.horizontal, 12)
                    }
                    Button { model.closedExpanded.toggle() } label: {
                        header {
                            HStack(spacing: 4) {
                                Text("Đã đóng gần đây")
                                Image(systemName: model.closedExpanded ? "chevron.down" : "chevron.right")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if model.closedExpanded {
                        let offset = model.openRows.count
                        ForEach(Array(model.closedRows.enumerated()), id: \.element.notebook) { index, item in
                            row(offset + index, symbol: Self.symbol(item.kind), title: item.title,
                                subtitle: TabSearch.closedLabel(item.closedAt, now: Date()),
                                onClose: nil) {
                                model.reopen(item)
                            }
                        }
                    }
                }
            }
        }
    }

    private func header<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        label()
            .font(Theme.Fonts.caption)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: Self.headerHeight, alignment: .leading)
    }

    private func row(_ index: Int, symbol: String, title: String, subtitle: String, onClose: (() -> Void)?,
                     action: @escaping () -> Void) -> some View {
        let highlighted = model.highlight == index
        let hovered = hoveredRow == index
        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(Theme.Fonts.body)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Theme.Fonts.body)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitle)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
            if let onClose, hovered {
                IconButton(symbol: "xmark", size: 20, help: "Đóng tab", action: onClose)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(highlighted ? Theme.accentSoft : hovered ? Theme.hover : .clear)
        )
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { inside in
            if inside {
                hoveredRow = index
                model.hover(row: index)
            } else if hoveredRow == index {
                hoveredRow = nil
            }
        }
        .id(index)
    }

    /// `TabModel.Kind.symbol` của loại sổ (nil = tab thư viện).
    private static func symbol(_ kind: NotebookKind?) -> String {
        switch kind {
        case nil: return TabModel.Kind.library.symbol
        case .notebook: return TabModel.Kind.notebook.symbol
        case .whiteboard: return TabModel.Kind.whiteboard.symbol
        }
    }
}
