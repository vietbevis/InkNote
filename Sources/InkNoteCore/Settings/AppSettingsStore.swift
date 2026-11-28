import Foundation
import CoreGraphics

/// Bút mặc định mà mỗi lần mở InkNote bắt đầu từ đó.
public struct DefaultPen: Codable, Equatable, Sendable {
    public var style: PenStyle
    public var color: RGBA
    public var width: Double
    public init(style: PenStyle, color: RGBA, width: Double) { self.style = style; self.color = color; self.width = width }
    public static let builtIn = DefaultPen(style: .ballpoint, color: .ink, width: 2)
}

/// Cài đặt ứng dụng (cửa sổ Cài đặt), lưu trong `UserDefaults`. Giá trị thiếu hoặc không đọc được → mặc định có sẵn.
/// Test và SNAP luôn truyền `UserDefaults(suiteName:)` riêng — không bao giờ `.standard`.
@MainActor
public final class AppSettingsStore: ObservableObject {
    /// Cùng cách cô lập như `PenSettingsStore.shared`.
    public static let shared: AppSettingsStore = {
        if PenSettingsStore.shouldIsolate(environment: ProcessInfo.processInfo.environment,
                                          xctestLoaded: NSClassFromString("XCTestCase") != nil) {
            let name = "inknote.settings.isolated.\(ProcessInfo.processInfo.processIdentifier)"
            let d = UserDefaults(suiteName: name)!
            d.removePersistentDomain(forName: name)
            return AppSettingsStore(defaults: d)
        }
        return AppSettingsStore(defaults: .standard)
    }()

    public static let builtInText = TextContent(string: "", fontSize: 16, color: .ink)

    let defaults: UserDefaults

    private enum Key {
        static let defaultPen = "inknote.settings.defaultPen"
        static let defaultText = "inknote.settings.defaultText"
        static let keepRunning = "inknote.settings.keepRunning"
        static let libraryPath = "inknote.settings.libraryPath"
        static let openWindowAtLogin = "inknote.settings.openWindowAtLogin"
        static let overlayReadyAtLogin = "inknote.settings.overlayReadyAtLogin"
    }

    @Published public var defaultPen: DefaultPen { didSet { Self.writeJSON(defaultPen, Key.defaultPen, defaults) } }
    @Published public var defaultText: TextContent {
        didSet {
            var t = defaultText
            t.string = ""; t.runs = nil; t.fill = nil
            Self.writeJSON(t, Key.defaultText, defaults)
        }
    }
    @Published public var keepRunningAfterLastWindowClosed: Bool {
        didSet { defaults.set(keepRunningAfterLastWindowClosed, forKey: Key.keepRunning) }
    }
    @Published public var libraryPath: String? {
        didSet {
            if let libraryPath { defaults.set(libraryPath, forKey: Key.libraryPath) }
            else { defaults.removeObject(forKey: Key.libraryPath) }
        }
    }
    @Published public var openWindowAtLogin: Bool {
        didSet { defaults.set(openWindowAtLogin, forKey: Key.openWindowAtLogin) }
    }
    @Published public var overlayReadyAtLogin: Bool {
        didSet { defaults.set(overlayReadyAtLogin, forKey: Key.overlayReadyAtLogin) }
    }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        defaultPen = Self.readJSON(DefaultPen.self, Key.defaultPen, defaults) ?? .builtIn
        defaultText = Self.readJSON(TextContent.self, Key.defaultText, defaults) ?? Self.builtInText
        keepRunningAfterLastWindowClosed = defaults.bool(forKey: Key.keepRunning)
        libraryPath = defaults.string(forKey: Key.libraryPath)
        openWindowAtLogin = defaults.bool(forKey: Key.openWindowAtLogin)
        overlayReadyAtLogin = defaults.bool(forKey: Key.overlayReadyAtLogin)
    }

    /// Áp một thay đổi kiểu chữ lên chữ mặc định (như khi chỉnh kiểu mà chưa chọn hộp nào).
    public func applyTextChange(_ change: TextStyleChange) {
        defaultText = defaultText.applying(change, to: nil)
    }

    private static func readJSON<T: Decodable>(_ type: T.Type, _ key: String, _ d: UserDefaults) -> T? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private static func writeJSON<T: Encodable>(_ v: T, _ key: String, _ d: UserDefaults) {
        if let data = try? JSONEncoder().encode(v) { d.set(data, forKey: key) }
    }
}
