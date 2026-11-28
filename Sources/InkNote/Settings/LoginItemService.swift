import AppKit
import InkNoteCore
import ServiceManagement

/// Mục đăng nhập của InkNote. Một mục chung cho "Mở InkNote khi đăng nhập máy" và "Sẵn sàng khi đăng nhập máy".
@MainActor
protocol LoginItemService: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

/// Mục đăng nhập thật: chính app (`SMAppService.mainApp`).
final class MainAppLoginItem: LoginItemService {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notRegistered: .notRegistered
        case .notFound: .notFound
        @unknown default: .notFound
        }
    }

    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Mục đăng nhập giả (test, probe, SNAP): đếm số lần đăng ký / gỡ, không bao giờ gọi `SMAppService`.
final class FakeLoginItem: LoginItemService {
    private(set) var status: LoginItemStatus = .notRegistered
    private(set) var registerCount = 0
    private(set) var unregisterCount = 0
    private(set) var openSystemSettingsCount = 0
    /// Trạng thái sau khi đăng ký (`.requiresApproval` để thử thông báo cần cho phép).
    var statusAfterRegister: LoginItemStatus = .enabled
    /// Lỗi ném ra ở lần đăng ký / gỡ kế tiếp (thử dòng báo lỗi).
    var nextError: Error?

    func register() throws {
        if let error = nextError { nextError = nil; throw error }
        registerCount += 1
        status = statusAfterRegister
    }

    func unregister() throws {
        if let error = nextError { nextError = nil; throw error }
        unregisterCount += 1
        status = .notRegistered
    }

    func openSystemSettings() { openSystemSettingsCount += 1 }

    /// Đặt lại về chưa đăng ký (probe bắt đầu một nhóm kiểm tra mới).
    func reset() {
        status = .notRegistered
        registerCount = 0
        unregisterCount = 0
        openSystemSettingsCount = 0
        statusAfterRegister = .enabled
        nextError = nil
    }
}

enum LoginItems {
    /// Cô lập như `AppSettingsStore.shared`: dưới XCTest, SNAP và các probe là `FakeLoginItem`.
    @MainActor static let shared: LoginItemService =
        PenSettingsStore.shouldIsolate(environment: ProcessInfo.processInfo.environment,
                                       xctestLoaded: NSClassFromString("XCTestCase") != nil)
            ? FakeLoginItem() : MainAppLoginItem()
}
