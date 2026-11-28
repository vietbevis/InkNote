import InkNoteCore
import SwiftUI

/// Mục đang xem của trang Cài đặt (dùng chung mọi tab; probe đặt trực tiếp).
@MainActor
final class SettingsPage: ObservableObject {
    static let shared = SettingsPage()
    enum Section: Hashable { case app, overlay }
    @Published var section: Section = .app
}

/// Cài đặt trong vùng chính của thư viện (cạnh thanh bên, trong một ScrollView): tiêu đề lớn ở cùng chỗ tiêu đề mục
/// thư viện, hai mục "Ứng dụng" / "Vẽ trên màn hình", mỗi nhóm là một thẻ.
struct SettingsView: View {
    @ObservedObject var settings: AppSettingsStore
    @ObservedObject private var page = SettingsPage.shared

    init(settings: AppSettingsStore) { self.settings = settings }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Text("Cài đặt")
                    .font(Theme.Fonts.largeTitle)
                    .foregroundStyle(Theme.textPrimary)
                SegmentedPills(selection: $page.section, options: [(.app, "Ứng dụng"), (.overlay, "Vẽ trên màn hình")])
                    .padding(2)
                    .background(Capsule().fill(Theme.hover))
            }
            switch page.section {
            case .app: appSection
            case .overlay: overlaySection
            }
        }
        .frame(maxWidth: 640, alignment: .topLeading)
        // Lề như đầu trang thư viện (`LibraryHeader`): đổi giữa một mục và Cài đặt, tiêu đề không nhảy chỗ.
        .padding(.leading, 32)
        .padding(.trailing, 24)
        .padding(.top, Theme.Chrome.tabBarHeight + 18)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Ứng dụng

    private var appSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            SettingsCard {
                SettingsRow(title: "Đóng cửa sổ cuối cùng không thoát InkNote",
                            subtitle: "InkNote vẫn chạy trên thanh menu.") {
                    Toggle("Đóng cửa sổ cuối cùng không thoát InkNote", isOn: $settings.keepRunningAfterLastWindowClosed)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
            SettingsSection(title: "Bút mặc định") { DefaultPenControls(settings: settings) }
            SettingsSection(title: "Chữ mặc định") { DefaultTextControls(settings: settings) }
            SettingsSection(title: "Thư mục lưu sổ") {
                LibraryFolderRow(manager: .shared, library: WindowManager.shared.library)
            }
        }
    }

    // MARK: Vẽ trên màn hình

    private var overlaySection: some View {
        SettingsCard {
            HStack(alignment: .center, spacing: Theme.Space.l) {
                Image(systemName: "pencil.and.scribble")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(Theme.accentSoft))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Vẽ trên màn hình")
                        .font(Theme.Fonts.title)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Vẽ ghi chú ngay trên màn hình, trên mọi ứng dụng, rồi quay lại làm việc.")
                        .font(Theme.Fonts.body)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Theme.Space.l + 4)
            SettingsDivider()
            SettingsRow(title: "Phím tắt:") {
                HStack(spacing: 6) {
                    ForEach(["⌃", "⌥", "D"], id: \.self) { KeyCap(label: $0) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ScreenOverlayHotKey.display)
            }
            if HotKeyCenter.shared.registrationFailed {
                SettingsDivider()
                Text(ScreenOverlayHotKey.registrationFailedMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
                    .padding(Theme.Space.l)
            }
        }
    }
}
