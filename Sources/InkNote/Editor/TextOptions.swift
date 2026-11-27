import AppKit
import InkNoteCore
import SwiftUI

/// Màu chữ: bảng màu bút, trạng thái chọn theo vùng bôi đen / hộp chọn; đổi màu đi qua `applyTextStyle`.
struct TextColorControls: View {
    let editor: NotebookEditor
    @ObservedObject var style: TextStyleState

    var body: some View {
        let current = style.current.color
        HStack(spacing: 0) {
            ForEach(RGBA.penPalette, id: \.self) { c in
                ColorSwatch(color: Color(nsColor: c.nsColor), selected: c == current, help: "Màu chữ") {
                    editor.applyTextStyle(.color(c))
                }
            }
            CustomColorButton(custom: current.flatMap { RGBA.penPalette.contains($0) ? nil : $0.withAlpha(1).nsColor },
                              current: current?.withAlpha(1).nsColor) { ns in
                editor.applyTextStyle(.color(RGBA(nsColor: ns)))
            }
        }
    }
}

/// Cỡ chữ: − [cỡ ▾] + (hiện "—" khi vùng chọn có nhiều cỡ).
struct TextSizeControls: View {
    let editor: NotebookEditor
    @ObservedObject var style: TextStyleState

    var body: some View {
        let size = style.current.fontSize
        HStack(spacing: 0) {
            IconButton(symbol: "minus", size: 24, help: "Chữ nhỏ hơn") { editor.applyTextStyle(.fontSizeStep(-1)) }
            Menu {
                ForEach(TextContent.fontSizeSteps, id: \.self) { s in
                    Button("\(Int(s)) pt") { editor.applyTextStyle(.fontSize(s)) }
                }
            } label: {
                Text(size.map { "\(Int($0.rounded())) pt" } ?? "—")
                    .font(Theme.Fonts.number)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 42)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Chọn cỡ chữ")
            .accessibilityLabel("Cỡ chữ")
            IconButton(symbol: "plus", size: 24, help: "Chữ lớn hơn") { editor.applyTextStyle(.fontSizeStep(1)) }
        }
        .padding(.horizontal, 2)
        .background(Capsule().fill(Theme.hover))
        .padding(.leading, 6)
    }
}

/// Đậm / nghiêng / gạch chân (bật = đang bật cho toàn vùng chọn).
struct TextStyleControls: View {
    let editor: NotebookEditor
    @ObservedObject var style: TextStyleState

    var body: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "bold", selected: style.current.bold, size: 28, help: "Đậm (⌘B)") { editor.applyTextStyle(.bold) }
            IconButton(symbol: "italic", selected: style.current.italic, size: 28, help: "Nghiêng (⌘I)") { editor.applyTextStyle(.italic) }
            IconButton(symbol: "underline", selected: style.current.underline, size: 28, help: "Gạch chân (⌘U)") { editor.applyTextStyle(.underline) }
        }
        .padding(.leading, 4)
    }
}

/// Tô nền theo đoạn (như bút dạ quang phía sau chữ): "Không nền", vài màu nhạt và ColorPicker.
/// Bấm lại đúng màu đang tô cả vùng chọn = bỏ tô.
struct TextHighlightControls: View {
    let editor: NotebookEditor
    @ObservedObject var style: TextStyleState

    static let palette: [RGBA] = [
        RGBA(1.00, 0.95, 0.65), RGBA(1.00, 0.86, 0.90), RGBA(0.82, 0.91, 1.00),
        RGBA(0.84, 0.95, 0.84), RGBA(0.90, 0.85, 0.98), RGBA(0.90, 0.90, 0.92),
    ]

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "highlighter")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .padding(.trailing, 2)
                .accessibilityHidden(true)
            NoFillSwatch(selected: style.current.highlight == .off) { editor.applyTextStyle(.highlight(nil)) }
            ForEach(Self.palette, id: \.self) { c in
                ColorSwatch(color: Color(nsColor: c.nsColor), selected: style.current.highlight == .uniform(c), help: "Tô nền chữ") {
                    editor.applyTextStyle(.highlight(c))
                }
            }
            CustomColorButton(custom: style.current.highlight.color.flatMap { Self.palette.contains($0) ? nil : $0.withAlpha(1).nsColor },
                              current: style.current.highlight.color?.withAlpha(1).nsColor) { ns in
                editor.applyTextStyle(.highlight(RGBA(nsColor: ns)))
            }
        }
        .padding(.leading, 6)
    }
}

private struct NoFillSwatch: View {
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Theme.surface)
                .frame(width: 20, height: 20)
                .overlay(Capsule().fill(Theme.danger).frame(width: 22, height: 1.5).rotationEffect(.degrees(-45)))
                .clipShape(Circle())
                .hairlineBorder(Circle(), Theme.swatchBorder)
                .padding(3)
                .hairlineBorder(Circle(), selected ? Theme.accent : .clear, width: 2)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Không tô nền")
        .accessibilityLabel("Không tô nền")
    }
}

/// Căn lề trái / giữa / phải.
struct TextAlignControls: View {
    let editor: NotebookEditor
    @ObservedObject var style: TextStyleState

    private static let items: [(TextAlign, String, String)] = [
        (.left, "text.alignleft", "Căn trái"), (.center, "text.aligncenter", "Căn giữa"), (.right, "text.alignright", "Căn phải"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.items, id: \.0) { a, symbol, help in
                IconButton(symbol: symbol, selected: style.align == a, size: 28, help: help) { editor.applyTextStyle(.align(a)) }
            }
        }
        .padding(.leading, 4)
    }
}
