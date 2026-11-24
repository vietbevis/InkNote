import SwiftUI

/// Lớp phủ tối giản khi đang nhập/xuất tài liệu: vòng xoay + thông báo. Giao diện sẽ được làm lại ở task thiết kế.
struct BusyOverlay: View {
    let message: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.12)
            VStack(spacing: 10) {
                ProgressView()
                Text(message).font(.callout)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
        .contentShape(Rectangle())   // chặn thao tác bên dưới trong lúc chạy
        .transition(.opacity)
    }
}
