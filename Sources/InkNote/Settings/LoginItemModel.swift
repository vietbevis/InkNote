import AppKit
import InkNoteCore

/// Hai lựa chọn mở khi đăng nhập (lưu trong `AppSettingsStore`) và một mục đăng nhập chung (`LoginItemService`):
/// đổi lựa chọn thì đăng ký / gỡ mục cho khớp; người dùng gỡ mục ở Cài đặt hệ thống thì tắt cả hai lựa chọn.
@MainActor
final class LoginItemModel: ObservableObject {
    static let shared = LoginItemModel(settings: .shared, service: LoginItems.shared)

    static func errorText(_ reason: String) -> String { "Không bật được mở khi đăng nhập: \(reason)" }

    /// Hàng trong Cài đặt: "Mở InkNote khi đăng nhập máy" và "Sẵn sàng khi đăng nhập máy".
    enum Row { case openWindow, overlayReady }

    let settings: AppSettingsStore
    let service: LoginItemService
    /// Mục đăng nhập đang chờ người dùng cho phép trong Cài đặt hệ thống.
    @Published private(set) var needsApproval = false
    @Published var errorText: String?
    /// Hàng người dùng đổi gần nhất: lỗi hiện dưới hàng này.
    @Published private(set) var lastChangedRow: Row = .openWindow

    init(settings: AppSettingsStore, service: LoginItemService) {
        self.settings = settings
        self.service = service
    }

    /// Ô bật hiện "bật" khi lựa chọn bật và mục đăng nhập đã đăng ký (kể cả đang chờ cho phép).
    var openWindowAtLogin: Bool { settings.openWindowAtLogin && isRegistered }
    var overlayReadyAtLogin: Bool { settings.overlayReadyAtLogin && isRegistered }

    /// Hàng hiện thông báo cần cho phép: hàng vừa đổi nếu đang bật, không thì hàng còn lại (đang bật).
    var approvalRow: Row? {
        guard needsApproval else { return nil }
        let other: Row = lastChangedRow == .openWindow ? .overlayReady : .openWindow
        return isOn(lastChangedRow) ? lastChangedRow : other
    }

    /// Hàng hiện dòng lỗi.
    var errorRow: Row? { errorText == nil ? nil : lastChangedRow }

    func isOn(_ row: Row) -> Bool {
        switch row {
        case .openWindow: openWindowAtLogin
        case .overlayReady: overlayReadyAtLogin
        }
    }

    private var isRegistered: Bool { [.enabled, .requiresApproval].contains(service.status) }

    func setOpenWindowAtLogin(_ on: Bool) {
        lastChangedRow = .openWindow
        let old = settings.openWindowAtLogin
        settings.openWindowAtLogin = on
        if !applyRegistration() { settings.openWindowAtLogin = old }
        refresh()
    }

    func setOverlayReadyAtLogin(_ on: Bool) {
        lastChangedRow = .overlayReady
        let old = settings.overlayReadyAtLogin
        settings.overlayReadyAtLogin = on
        if !applyRegistration() { settings.overlayReadyAtLogin = old }
        refresh()
    }

    /// Đọc lại trạng thái mục đăng nhập (Cài đặt hiện ra, app được kích hoạt lại, sau mỗi lần đổi).
    func refresh() {
        let status = service.status
        let r = AppLifecycleRules.reconcile(openWindowAtLogin: settings.openWindowAtLogin,
                                            overlayReadyAtLogin: settings.overlayReadyAtLogin, status: status)
        if settings.openWindowAtLogin != r.openWindowAtLogin { settings.openWindowAtLogin = r.openWindowAtLogin }
        if settings.overlayReadyAtLogin != r.overlayReadyAtLogin { settings.overlayReadyAtLogin = r.overlayReadyAtLogin }
        needsApproval = status == .requiresApproval
            && AppLifecycleRules.shouldRegisterLoginItem(openWindowAtLogin: r.openWindowAtLogin,
                                                         overlayReadyAtLogin: r.overlayReadyAtLogin)
        objectWillChange.send()   // trạng thái của dịch vụ không phát; ô bật đọc lại nó
    }

    func openSystemSettings() { service.openSystemSettings() }

    /// Đăng ký / gỡ cho khớp `shouldRegisterLoginItem`. Lỗi → đặt `errorText`, trả `false`.
    private func applyRegistration() -> Bool {
        let want = AppLifecycleRules.shouldRegisterLoginItem(openWindowAtLogin: settings.openWindowAtLogin,
                                                             overlayReadyAtLogin: settings.overlayReadyAtLogin)
        do {
            if want, !isRegistered { try service.register() }
            if !want, isRegistered { try service.unregister() }
            errorText = nil
            return true
        } catch {
            errorText = Self.errorText(error.localizedDescription)
            return false
        }
    }
}
