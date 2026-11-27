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
            if tool == .text { TextColorControls(editor: editor, style: editor.textStyle) } else { colors(for: tool) }
        case .widths: widths(for: tool)
        case .penStyle:
            IconMenu(symbol: editor.penStyle.symbol, help: "Kiểu nét") {
                ForEach(PenStyle.allCases, id: \.self) { s in
                    Toggle(isOn: Binding(get: { editor.penStyle == s }, set: { _ in editor.penStyle = s })) {
                        Image(nsImage: PenStyleSampleImages.image(for: s))
                    }
                    .accessibilityLabel(s.title)
                    .help(s.title)
                }
            }
        case .favorites:
            FavoritePensMenu(editor: editor)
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
            TextSizeControls(editor: editor, style: editor.textStyle)
        case .textStyle: TextStyleControls(editor: editor, style: editor.textStyle)
        case .textHighlight: TextHighlightControls(editor: editor, style: editor.textStyle)
        case .textAlign: TextAlignControls(editor: editor, style: editor.textStyle)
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
        // Chỉ biểu tượng (tên ở tooltip/trợ năng): giữ bộ lasso + hộp chữ — bộ rộng nhất — vừa một hàng ở 1280 pt.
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

/// Menu ⭐ Bút yêu thích: chọn bút đã lưu, lưu bút hiện tại, xoá. Làm mới khi danh sách đổi ở bất kỳ cửa sổ nào.
private struct FavoritePensMenu: View {
    @ObservedObject var editor: NotebookEditor
    @State private var presets: [PenPreset] = []

    private static func swatch(_ c: RGBA) -> NSImage {
        let img = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            c.withAlpha(1).nsColor.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)).fill()
            NSColor.black.withAlphaComponent(0.25).setStroke()
            NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
            return true
        }
        img.isTemplate = false
        return img
    }

    private var canSave: Bool {
        presets.count < PenSettingsStore.maxPresets
            && !presets.contains { $0.color == editor.penColor && $0.width == editor.penWidth && $0.style == editor.penStyle }
    }

    var body: some View {
        IconMenu(symbol: "star", help: "Bút yêu thích") {
            ForEach(presets) { p in
                Button { editor.applyPreset(p) } label: {
                    Label { Text(p.label) } icon: { Image(nsImage: Self.swatch(p.color)) }
                }
            }
            if !presets.isEmpty { Divider() }
            Button("Lưu bút hiện tại") { _ = editor.saveCurrentPenAsPreset(); reload() }
                .disabled(!canSave)
            if !presets.isEmpty {
                Menu("Xoá bút đã lưu") {
                    ForEach(presets) { p in
                        Button { editor.penSettings.removePreset(id: p.id); reload() } label: {
                            Label { Text(p.label) } icon: { Image(nsImage: Self.swatch(p.color)) }
                        }
                    }
                }
            }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: PenSettingsStore.presetsDidChange)) { _ in reload() }
    }

    private func reload() { presets = editor.penSettings.presets }
}
