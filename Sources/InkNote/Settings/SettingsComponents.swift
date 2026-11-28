import SwiftUI

/// Thẻ nhóm cài đặt: nền `surface`, bo `Radius.lg`, viền mảnh, bóng nhẹ như các bảng nổi của app.
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: shape)
            .clipShape(shape)
            .hairlineBorder(shape)
            .themeShadow(.soft)
    }
}

/// Nhãn nhỏ viết hoa phía trên một thẻ, rồi thẻ.
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.textSecondary)
                .padding(.leading, Theme.Space.s)
                .accessibilityAddTraits(.isHeader)
            SettingsCard { content }
        }
    }
}

/// Một hàng trong thẻ: nhãn (kèm phụ đề) bên trái, điều khiển bên phải.
struct SettingsRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Theme.Space.m)
            control
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
        .frame(minHeight: 52)
    }
}

/// Vạch ngăn mảnh giữa các hàng (thụt lề như nhãn).
struct SettingsDivider: View {
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, Theme.Space.l)
    }
}

/// Dải xem trước ở đầu thẻ: giấy (cố định trắng — nét mực thật không nhuộm theo giao diện) có viền mảnh.
struct SettingsPreviewStrip<Content: View>: View {
    var height: CGFloat = 84
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
        content
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .background(Color(white: 0.985), in: shape)
            .hairlineBorder(shape)
            .padding(Theme.Space.m)
    }
}

/// Phím bấm nhỏ bo góc (⌃ ⌥ D).
struct KeyCap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.textPrimary)
            .frame(minWidth: 28, minHeight: 28)
            .padding(.horizontal, 4)
            .background(Theme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .hairlineBorder(RoundedRectangle(cornerRadius: 7, style: .continuous), Theme.swatchBorder)
            .themeShadow(.soft)
    }
}
