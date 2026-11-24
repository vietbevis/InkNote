import AppKit
import InkNoteCore
import SwiftUI

/// Tuỳ chọn theo ngữ cảnh của công cụ đang chọn; nhóm nào hiện do `ToolOptionsModel` (Core) quyết định.
struct ToolOptionsBar: View {
    @ObservedObject var editor: NotebookEditor
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tool = editor.tool
        HStack(spacing: 4) {
            ForEach(ToolOptionsModel.sections(for: tool, hasSelection: editor.selection != nil), id: \.self) { section in
                view(for: section, tool: tool)
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private func view(for section: ToolOptionSection, tool: Tool) -> some View {
        switch section {
        case .colors: colors(for: tool)
        case .widths: widths(for: tool)
        case .pressure:
            TogglePill(title: "Lực nhấn", symbol: "hand.draw", isOn: $editor.usePressure,
                       help: "Dùng lực nhấn của bút trên bảng vẽ để thay đổi độ dày nét")
                .padding(.leading, 4)
        case .straighten:
            TogglePill(title: "Tự kẻ thẳng", symbol: "line.diagonal", isOn: $editor.straightHighlighter,
                       help: "Nét gần thẳng sẽ được nắn thẳng. Giữ ⇧ để luôn kẻ thẳng.")
                .padding(.leading, 4)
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
            TextSizeStepper(size: $editor.textSize)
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
        case .duplicate:
            PillButton(title: "Nhân bản", symbol: "plus.square.on.square", kind: .subtle) { editor.duplicateSelection() }
                .help("Nhân bản vùng chọn (⌘D)")
        case .delete:
            PillButton(title: "Xoá", symbol: "trash", kind: .danger) { editor.deleteSelection() }
                .help("Xoá vùng chọn (⌫)")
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
            CustomColorButton(custom: palette.contains(current) ? nil : current.withAlpha(1).nsColor) { ns in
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
        let current = tool == .highlighter ? editor.highlighterWidth : editor.penWidth
        let color = (tool == .highlighter ? editor.highlighterColor : editor.penColor).withAlpha(1)
        return HStack(spacing: 0) {
            ForEach(ToolOptionsModel.widths(for: tool), id: \.self) { w in
                WidthDot(diameter: min(18, w > 6 ? 4 + w * 0.6 : 3 + w * 2),
                         color: dotColor(color),
                         selected: abs(current - w) < 0.01,
                         help: "Độ dày \(String(format: "%g", Double(w))) pt") {
                    if tool == .highlighter { editor.highlighterWidth = w } else { editor.penWidth = w }
                }
            }
        }
        .padding(.leading, 4)
    }
}

/// Bước cỡ chữ: [−] 16 pt [+] trong một viên thuốc.
private struct TextSizeStepper: View {
    @Binding var size: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "minus", size: 24, help: "Chữ nhỏ hơn") { size = max(8, size - 2) }
                .disabled(size <= 8)
            Text("\(Int(size)) pt")
                .font(Theme.Fonts.number)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 42)
            IconButton(symbol: "plus", size: 24, help: "Chữ lớn hơn") { size = min(72, size + 2) }
                .disabled(size >= 72)
        }
        .padding(.horizontal, 2)
        .background(Capsule().fill(Theme.hover))
        .padding(.leading, 6)
    }
}
