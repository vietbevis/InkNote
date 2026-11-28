import AppKit
import InkNoteCore
import SwiftUI

/// Cài đặt trong vùng chính của thư viện (cạnh thanh bên, trong một ScrollView): tiêu đề lớn ở cùng chỗ tiêu đề mục
/// thư viện, rồi một cột thẻ: các cài đặt của ứng dụng, sau cùng là nhóm "Vẽ trên màn hình".
struct SettingsView: View {
    @ObservedObject var settings: AppSettingsStore
    @ObservedObject var login: LoginItemModel

    init(settings: AppSettingsStore, login: LoginItemModel) {
        self.settings = settings
        self.login = login
    }

    static let openWindowAtLoginTitle = "Mở InkNote khi đăng nhập máy"
    static let overlayReadyAtLoginTitle = "Sẵn sàng khi đăng nhập máy"
    static let overlayReadyAtLoginSubtitle =
        "Chạy nền, chỉ có biểu tượng trên thanh menu. Bấm ⌃⌥D để vẽ mà không cần mở InkNote."
    static let approvalText = "Cần cho phép trong Cài đặt hệ thống › Chung › Mục đăng nhập"

    #if DEBUG
    /// Probe: các nhóm đã dựng (bút mặc định và vẽ trên màn hình phải cùng một trang).
    static var debugGroups: Set<String> = []
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Text("Cài đặt")
                .font(Theme.Fonts.largeTitle)
                .foregroundStyle(Theme.textPrimary)
            appGroups
            overlayGroup
        }
        .frame(maxWidth: 640, alignment: .topLeading)
        // Lề như đầu trang thư viện (`LibraryHeader`): đổi giữa một mục và Cài đặt, tiêu đề không nhảy chỗ.
        .padding(.leading, 32)
        .padding(.trailing, 24)
        .padding(.top, 18)   // ScrollView của trang bắt đầu dưới thanh tab (`LibraryView`)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Người dùng có thể gỡ / cho phép mục đăng nhập ở Cài đặt hệ thống: đọc lại khi hiện và khi quay lại app.
        .onAppear { login.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login.refresh()
        }
    }

    // MARK: Ứng dụng

    private var appGroups: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            SettingsCard {
                SettingsRow(title: "Đóng cửa sổ cuối cùng không thoát InkNote",
                            subtitle: "InkNote vẫn chạy trên thanh menu.") {
                    Toggle("Đóng cửa sổ cuối cùng không thoát InkNote", isOn: $settings.keepRunningAfterLastWindowClosed)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                SettingsDivider()
                loginRow(.openWindow, title: Self.openWindowAtLoginTitle)
            }
            SettingsSection(title: "Bút mặc định") { DefaultPenControls(settings: settings) }
                .onAppear { record("pen") }
            SettingsSection(title: "Chữ mặc định") { DefaultTextControls(settings: settings) }
            SettingsSection(title: "Thư mục lưu sổ") {
                LibraryFolderRow(manager: .shared, library: WindowManager.shared.library)
            }
        }
    }

    // MARK: Vẽ trên màn hình

    private var overlayGroup: some View {
        SettingsSection(title: "Vẽ trên màn hình") {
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
            SettingsDivider()
            loginRow(.overlayReady, title: Self.overlayReadyAtLoginTitle, subtitle: Self.overlayReadyAtLoginSubtitle)
        }
        .onAppear { record("overlay") }
    }

    // MARK: Mở khi đăng nhập

    /// Hàng bật/tắt mở khi đăng nhập, kèm thông báo cần cho phép hoặc dòng lỗi ngay dưới (cùng thẻ).
    @ViewBuilder
    private func loginRow(_ row: LoginItemModel.Row, title: String, subtitle: String? = nil) -> some View {
        SettingsRow(title: title, subtitle: subtitle) {
            Toggle(title, isOn: Binding(
                get: { login.isOn(row) },
                set: { on in
                    switch row {
                    case .openWindow: login.setOpenWindowAtLogin(on)
                    case .overlayReady: login.setOverlayReadyAtLogin(on)
                    }
                }))
                .toggleStyle(.switch)
                .labelsHidden()
        }
        if login.approvalRow == row {
            SettingsDivider()
            HStack(spacing: Theme.Space.m) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text(Self.approvalText)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.Space.m)
                PillButton(title: "Mở Cài đặt hệ thống", symbol: "arrow.up.forward.app", kind: .subtle) {
                    login.openSystemSettings()
                }
            }
            .padding(.horizontal, Theme.Space.l)
            .padding(.vertical, Theme.Space.m)
        }
        if login.errorRow == row, let error = login.errorText {
            SettingsDivider()
            Text(error)
                .font(.system(size: 12))
                .foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Theme.Space.l)
        }
    }

    private func record(_ group: String) {
        #if DEBUG
        Self.debugGroups.insert(group)
        #endif
    }
}
