import AppKit
import InkNoteCore
import SwiftUI

/// Tuỳ chọn theo ngữ cảnh của một công cụ; nhóm nào hiện do `ToolOptionsModel` (Core) quyết định và được truyền
/// vào (thanh công cụ cũng dựng bản ẩn của mọi bộ để đo bộ rộng nhất).
struct ToolOptionsBar: View {
    @ObservedObject var editor: NotebookEditor
    let tool: Tool
    let sections: [ToolOptionSection]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(sections, id: \.self) { section in
                view(for: section, tool: tool)
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private func view(for section: ToolOptionSection, tool: Tool) -> some View {
        switch section {
        case .shapeKind:
            HStack(spacing: 2) {
                ForEach(ShapeKind.allCases) { k in
                    IconButton(symbol: k.symbol, selected: editor.shapeKind == k, size: 28, help: k.title) { editor.shapeKind = k }
                }
            }
            .padding(.trailing, 4)
        case .colors:
            if tool == .text { TextColorControls(style: editor.textStyle, apply: { editor.applyTextStyle($0) }) } else { colors(for: tool) }
        case .widths: widths(for: tool)
        case .penStyle:
            IconMenu(symbol: editor.penStyle.symbol, help: "Kiểu nét", dashed: editor.penStyle == .dashed) {
                ForEach(PenStyle.allCases, id: \.self) { s in
                    Toggle(isOn: Binding(get: { editor.penStyle == s }, set: { _ in editor.penStyle = s })) {
                        Image(nsImage: PenStyleSampleImages.image(for: s))
                    }
                    .accessibilityLabel(s.title)
                    .help(s.title)
                }
            }
        case .pressure:
            TogglePill(title: "Lực nhấn", symbol: "hand.draw", isOn: $editor.usePressure,
                       help: "Dùng lực nhấn của bút trên bảng vẽ để thay đổi độ dày nét")
                .padding(.leading, 4)
        case .straighten:
            TogglePill(title: "Tự kẻ thẳng", symbol: "line.diagonal", isOn: $editor.straightHighlighter,
                       help: "Nét gần thẳng sẽ được nắn thẳng. Giữ ⇧ để luôn kẻ thẳng.")
                .padding(.leading, 4)
        case .stabilizer:
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.slash")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                Slider(
                    value: Binding(
                        get: { Double(editor.stabilizerLevel) },
                        set: { editor.stabilizerLevel = Int($0.rounded()) }
                    ),
                    in: 0...Double(StrokeStabilizer.levels.upperBound),
                    step: 1
                )
                .controlSize(.small)
                .frame(width: 80)
                .accessibilityLabel("Chống run tay")
                Text(StrokeStabilizer.label(for: editor.stabilizerLevel))
                    .font(Theme.Fonts.number)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 36, alignment: .leading)
            }
            .padding(.leading, 6)
            .help("Chống run tay: làm mượt nét khi viết. Kéo về Tắt để vẽ đúng từng điểm bút.")
        case .eraserMode:
            SegmentedPills(selection: $editor.eraserMode, options: EraserMode.allCases.map { ($0, $0.title) })
        case .eraserSize:
            HStack(spacing: 6) {
                Slider(value: $editor.eraserSize, in: 6...60)
                    .controlSize(.small)
                    .frame(width: 96)
                Text("\(Int(editor.eraserSize)) pt")
                    .font(Theme.Fonts.number)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 36, alignment: .leading)
            }
            .padding(.leading, 6)
            .help("Cỡ tẩy")
        case .textSize:
            TextSizeControls(style: editor.textStyle, apply: { editor.applyTextStyle($0) })
        case .textStyle: TextStyleControls(style: editor.textStyle, apply: { editor.applyTextStyle($0) })
        case .textHighlight: TextHighlightControls(style: editor.textStyle, apply: { editor.applyTextStyle($0) })
        case .textAlign: TextAlignControls(style: editor.textStyle, apply: { editor.applyTextStyle($0) })
        case .hint:
            Text(ToolOptionsModel.hint(for: tool) ?? "")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 6)
        case .recolor:
            HStack(spacing: 0) {
                ForEach(RGBA.penPalette, id: \.self) { c in
                    ColorSwatch(color: Color(nsColor: c.nsColor), help: "Đổi màu vùng chọn") { editor.recolorSelection(c) }
                }
            }
        // Chỉ biểu tượng (tên ở tooltip/trợ năng): giữ bộ lasso + hộp chữ — bộ rộng nhất — vừa một hàng.
        case .duplicate:
            IconButton(symbol: "plus.square.on.square", size: 28, help: "Nhân bản vùng chọn (⌘D)") { editor.duplicateSelection() }
                .padding(.leading, 4)
        case .delete:
            IconButton(symbol: "trash", role: .destructive, size: 28, help: "Xoá vùng chọn (⌫)") { editor.deleteSelection() }
        }
    }

    // MARK: Màu

    @ViewBuilder
    private func colors(for tool: Tool) -> some View {
        let palette = tool == .highlighter ? RGBA.highlighterPalette : RGBA.penPalette
        let current = tool == .highlighter ? editor.highlighterColor : editor.penColor
        HStack(spacing: 0) {
            ForEach(palette, id: \.self) { c in
                ColorSwatch(color: Color(nsColor: c.withAlpha(1).nsColor), selected: c == current, help: "Chọn màu") {
                    pick(c, for: tool)
                }
            }
            CustomColorButton(custom: palette.contains(current) ? nil : current.withAlpha(1).nsColor,
                              current: current.withAlpha(1).nsColor) { ns in
                pick(RGBA(nsColor: ns), for: tool)
            }
        }
    }

    private func pick(_ c: RGBA, for tool: Tool) {
        switch tool {
        case .highlighter:
            editor.highlighterColor = c
        default:
            editor.penColor = c
            if tool == .pen, editor.selection != nil { editor.recolorSelection(c) }
        }
    }

    // MARK: Độ dày

    /// Chấm độ dày dùng màu nét; mực quá tối trên nền tối thì dùng màu chữ để vẫn thấy được.
    private func dotColor(_ c: RGBA) -> Color {
        let luminance = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
        if colorScheme == .dark && luminance < 0.3 { return Theme.textPrimary }
        return Color(nsColor: c.nsColor)
    }

    private func widths(for tool: Tool) -> some View {
        let slot = WidthSlot.slot(for: tool, penStyle: editor.penStyle)
        let current = tool == .highlighter ? editor.highlighterWidth : editor.penWidth
        let favs = slot.map { editor.penSettings.favouriteWidths(for: $0) } ?? []
        let ink = (tool == .highlighter ? editor.highlighterColor : editor.penColor).withAlpha(1)
        let color = dotColor(ink)
        return HStack(spacing: 0) {
            ForEach(Array(favs.enumerated()), id: \.offset) { _, w in
                WidthDot(diameter: WidthDot.diameter(forWidth: w),
                         color: color,
                         selected: abs(current - w) < 0.01,
                         help: "Độ dày \(WidthSlot.display(w)) pt") {
                    editor.setCurrentWidth(w)
                }
            }
            if let slot {
                CustomWidthButton(width: current, color: color,
                                  isCustom: !WidthSlot.isFavourite(current, in: favs),
                                  slot: slot, style: editor.penStyle, inkColor: ink,
                                  onChange: { editor.setCurrentWidth($0) },
                                  onSaveFavourite: { editor.saveCurrentWidthAsFavourite(at: $0) },
                                  favourites: { editor.penSettings.favouriteWidths(for: slot) })
            }
        }
        .padding(.leading, 4)
    }
}
