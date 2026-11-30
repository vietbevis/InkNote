import AppKit
import InkNoteCore
import SwiftUI

/// Bút mặc định: dải xem trước nét mẫu (đúng kiểu, màu, độ dày) rồi các hàng chọn kiểu, màu, độ dày.
/// Mỗi lần mở InkNote bắt đầu từ bút này.
struct DefaultPenControls: View {
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private var pen: DefaultPen { settings.defaultPen }
    private var styles: [PenStyle] { RailItem.pens.compactMap { if case .pen(let s) = $0 { s } else { nil } } }

    var body: some View {
        SettingsCard {
            SettingsPreviewStrip { sample }
            SettingsDivider()
            SettingsRow(title: "Kiểu bút") {
                HStack(spacing: 2) { ForEach(styles, id: \.self, content: styleButton) }
            }
            SettingsDivider()
            SettingsRow(title: "Màu") {
                HStack(spacing: 0) {
                    ForEach(RGBA.penPalette, id: \.self) { c in
                        ColorSwatch(color: Color(nsColor: c.withAlpha(1).nsColor), selected: c == pen.color, help: "Chọn màu") {
                            settings.defaultPen.color = c
                        }
                    }
                    CustomColorButton(custom: RGBA.penPalette.contains(pen.color) ? nil : pen.color.withAlpha(1).nsColor,
                                      current: pen.color.withAlpha(1).nsColor) { ns in
                        settings.defaultPen.color = RGBA(nsColor: ns)
                    }
                }
            }
            SettingsDivider()
            SettingsRow(title: "Độ dày") {
                let slot = WidthSlot.pen(pen.style)
                let favs = PenSettingsStore.shared.favouriteWidths(for: slot)
                HStack(spacing: 0) {
                    ForEach(Array(favs.enumerated()), id: \.offset) { _, w in
                        WidthDot(diameter: WidthDot.diameter(forWidth: w),
                                 color: dotColor(pen.color.withAlpha(1)),
                                 selected: abs(pen.width - Double(w)) < 0.01,
                                 help: "Độ dày \(String(format: "%g", Double(w))) pt") {
                            settings.defaultPen.width = Double(w)
                        }
                    }
                    CustomWidthButton(width: CGFloat(pen.width), color: dotColor(pen.color.withAlpha(1)),
                                      isCustom: !WidthSlot.isFavourite(CGFloat(pen.width), in: favs),
                                      slot: slot, style: pen.style, inkColor: pen.color,
                                      onChange: { settings.defaultPen.width = Double($0) },
                                      onSaveFavourite: nil, favourites: favs, live: false)
                }
            }
        }
    }

    @ViewBuilder private func styleButton(_ style: PenStyle) -> some View {
        let item = RailItem.pen(style)
        if style == .dashed {
            Button { settings.defaultPen.style = style } label: {
                DashedGlyph().frame(width: 32, height: 32)
            }
            .buttonStyle(IconButtonStyle(selected: pen.style == style, size: 32))
            .help(item.tooltip)
            .accessibilityLabel(item.tooltip)
        } else {
            IconButton(symbol: item.symbol, selected: pen.style == style, help: item.tooltip) {
                settings.defaultPen.style = style
            }
        }
    }

    /// Mực quá tối trên nền tối thì chấm dùng màu chữ để vẫn thấy được (như thanh tuỳ chọn).
    private func dotColor(_ c: RGBA) -> Color {
        let luminance = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
        if colorScheme == .dark && luminance < 0.3 { return Theme.textPrimary }
        return Color(nsColor: c.nsColor)
    }

    @ViewBuilder private var sample: some View {
        let size = PenStyleSample.size
        let scale = max(2, displayScale)
        if let cg = PenStyleSample.image(for: pen.style, color: pen.color, width: CGFloat(pen.width), scale: scale) {
            Image(decorative: cg, scale: scale)
                .resizable()
                .frame(width: size.width, height: size.height)
                .accessibilityLabel("Nét mẫu")
        }
    }
}
