import SwiftUI

/// Lớp phủ khi đang nhập/xuất tài liệu: bảng nổi với vòng xoay + thông báo; chặn thao tác bên dưới.
struct BusyOverlay: View {
    let message: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.10)
            FloatingPanel(radius: Theme.Radius.lg,
                          padding: EdgeInsets(top: 18, leading: 22, bottom: 18, trailing: 22)) {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(message)
                        .font(Theme.Fonts.headline)
                        .foregroundStyle(Theme.textPrimary)
                }
            }
        }
        .contentShape(Rectangle())   // chặn thao tác bên dưới trong lúc chạy
        .transition(.opacity)
        .accessibilityElement(children: .combine)
    }
}
