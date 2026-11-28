import InkNoteCore
import SwiftUI

/// Chữ mặc định: dòng "Chữ mẫu" dựng theo cài đặt, rồi các hàng màu, cỡ, kiểu / căn lề, tô nền (cùng các nút của thanh
/// tuỳ chọn chữ).
struct DefaultTextControls: View {
    @ObservedObject var settings: AppSettingsStore
    @StateObject private var style = TextStyleState()

    var body: some View {
        let apply: (TextStyleChange) -> Void = { settings.applyTextChange($0) }
        SettingsCard {
            SettingsPreviewStrip(height: 72) { sample }
            SettingsDivider()
            SettingsRow(title: "Màu chữ") { TextColorControls(style: style, apply: apply) }
            SettingsDivider()
            SettingsRow(title: "Cỡ chữ") { TextSizeControls(style: style, apply: apply) }
            SettingsDivider()
            SettingsRow(title: "Kiểu chữ") {
                HStack(spacing: 0) {
                    TextStyleControls(style: style, apply: apply)
                    TextAlignControls(style: style, apply: apply)
                }
            }
            SettingsDivider()
            SettingsRow(title: "Tô nền") { TextHighlightControls(style: style, apply: apply) }
        }
        .onAppear(perform: sync)
        .onReceive(settings.$defaultText) { _ in sync() }
    }

    private func sync() {
        let t = settings.defaultText
        style.setIfChanged(current: t.styles(in: nil), align: t.align)
    }

    private var sample: some View {
        let t = settings.defaultText
        let alignment: Alignment = t.align == .left ? .leading : (t.align == .center ? .center : .trailing)
        var font = Font.system(size: t.fontSize, weight: t.bold ? .bold : .regular)
        if t.italic { font = font.italic() }
        return Text("Chữ mẫu")
            .font(font)
            .underline(t.underline)
            .foregroundStyle(Color(nsColor: t.color.nsColor))
            .padding(.horizontal, 4)
            .background(t.highlight.map { Color(nsColor: $0.nsColor) } ?? .clear)
            .frame(maxWidth: .infinity, alignment: alignment)
            .padding(.horizontal, Theme.Space.l)
            .accessibilityLabel("Chữ mẫu")
    }
}
