import Foundation
import CoreGraphics

/// Bút yêu thích: màu + độ dày + kiểu nét.
public struct PenPreset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var color: RGBA
    public var width: CGFloat
    public var style: PenStyle

    public init(id: UUID = UUID(), color: RGBA, width: CGFloat, style: PenStyle) {
        self.id = id; self.color = color; self.width = width; self.style = style
    }

    /// Ví dụ "Bút máy · 3,2 pt" (dấu phẩy thập phân).
    public var label: String {
        let w = String(format: "%g", Double(width)).replacingOccurrences(of: ".", with: ",")
        return "\(style.title) · \(w) pt"
    }
}

/// Cài đặt bút được nhớ và danh sách bút yêu thích, dùng chung toàn ứng dụng, lưu trong `UserDefaults`.
/// Test và SNAP luôn truyền `UserDefaults(suiteName:)` riêng — không bao giờ `.standard`.
public final class PenSettingsStore: @unchecked Sendable {
    public static let maxPresets = 12
    public static let maxRecentColors = 8
    /// Phát (object = store) mỗi khi danh sách yêu thích đổi, để UI ở mọi cửa sổ làm mới.
    public static let presetsDidChange = Notification.Name("InkNote.PenSettingsStore.presetsDidChange")

    /// Ứng dụng: `.standard`. Khi chạy dưới XCTest dùng một suite tạm riêng, để test cũ dựng `NotebookEditor`
    /// bằng giá trị mặc định cũng không bao giờ đụng `.standard` của người dùng.
    /// Có nên dùng suite tạm thay vì `.standard`: chạy dưới XCTest hoặc bộ chụp ảnh SNAP (`INKNOTE_SNAPSHOT_DIR`).
    public static func shouldIsolate(environment: [String: String], xctestLoaded: Bool) -> Bool {
        xctestLoaded || environment["XCTestConfigurationFilePath"] != nil
            || !(environment["INKNOTE_SNAPSHOT_DIR"] ?? "").isEmpty
    }

    /// Ứng dụng: `.standard`. Dưới XCTest hoặc SNAP dùng một suite tạm riêng, để test cũ dựng `NotebookEditor`
    /// bằng giá trị mặc định (và bộ chụp ảnh) không bao giờ đọc/ghi `.standard` của người dùng.
    public static let shared: PenSettingsStore = {
        if shouldIsolate(environment: ProcessInfo.processInfo.environment,
                         xctestLoaded: NSClassFromString("XCTestCase") != nil) {
            let name = "inknote.isolated.\(ProcessInfo.processInfo.processIdentifier)"
            let d = UserDefaults(suiteName: name)!
            d.removePersistentDomain(forName: name)
            return PenSettingsStore(defaults: d)
        }
        return PenSettingsStore(defaults: .standard)
    }()

    let defaults: UserDefaults
    private let lock = NSLock()

    private enum Key {
        static let pen = "inknote.pen.current"
        static let highlighter = "inknote.pen.highlighter"
        static let presets = "inknote.pen.presets"
        static let recent = "inknote.pen.recentColors"
    }

    private struct PenRecord: Codable { var color: RGBA; var width: Double; var style: PenStyle }
    private struct HighlighterRecord: Codable { var color: RGBA; var width: Double }

    public init(defaults: UserDefaults) { self.defaults = defaults }

    private func read<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private func write<T: Encodable>(_ v: T?, _ key: String) {
        if let v, let d = try? JSONEncoder().encode(v) { defaults.set(d, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    public var pen: (color: RGBA, width: CGFloat, style: PenStyle)? {
        get { read(PenRecord.self, Key.pen).map { ($0.color, CGFloat($0.width), $0.style) } }
        set { write(newValue.map { PenRecord(color: $0.color, width: Double($0.width), style: $0.style) }, Key.pen) }
    }

    /// Ghi riêng từng trường (gộp vào bản đã lưu) để editor khác không bị đè giá trị mới hơn.
    /// `current`: giá trị của editor, dùng làm nền khi chưa có gì được lưu.
    public func updatePen(color: RGBA? = nil, width: CGFloat? = nil, style: PenStyle? = nil,
                          current: (color: RGBA, width: CGFloat, style: PenStyle)) {
        lock.lock(); defer { lock.unlock() }
        let base = pen ?? current
        pen = (color ?? base.color, width ?? base.width, style ?? base.style)
    }

    public func updateHighlighter(color: RGBA? = nil, width: CGFloat? = nil, current: (color: RGBA, width: CGFloat)) {
        lock.lock(); defer { lock.unlock() }
        let base = highlighter ?? current
        highlighter = (color ?? base.color, width ?? base.width)
    }

    public var highlighter: (color: RGBA, width: CGFloat)? {
        get { read(HighlighterRecord.self, Key.highlighter).map { ($0.color, CGFloat($0.width)) } }
        set { write(newValue.map { HighlighterRecord(color: $0.color, width: Double($0.width)) }, Key.highlighter) }
    }

    public var presets: [PenPreset] { read([PenPreset].self, Key.presets) ?? [] }

    @discardableResult
    public func addPreset(color: RGBA, width: CGFloat, style: PenStyle) -> Bool {
        lock.lock()
        var list = presets
        guard list.count < Self.maxPresets,
              !list.contains(where: { $0.color == color && $0.width == width && $0.style == style }) else {
            lock.unlock(); return false
        }
        list.append(PenPreset(color: color, width: width, style: style))
        write(list, Key.presets)
        lock.unlock()
        NotificationCenter.default.post(name: Self.presetsDidChange, object: self)
        return true
    }

    public func removePreset(id: UUID) {
        lock.lock()
        let list = presets
        let kept = list.filter { $0.id != id }
        guard kept.count != list.count else { lock.unlock(); return }
        write(kept, Key.presets)
        lock.unlock()
        NotificationCenter.default.post(name: Self.presetsDidChange, object: self)
    }

    /// Không bao giờ có hai màu cùng mã hex (dữ liệu cũ có thể còn trùng do sai số HSB).
    public var recentColors: [RGBA] {
        var seen = Set<String>()
        return (read([RGBA].self, Key.recent) ?? []).filter { seen.insert($0.hex).inserted }
    }

    public func noteRecentColor(_ c: RGBA) {
        lock.lock(); defer { lock.unlock() }
        let c = c.withAlpha(1)
        var list = recentColors.filter { $0.hex != c.hex }
        list.insert(c, at: 0)
        write(Array(list.prefix(Self.maxRecentColors)), Key.recent)
    }
}
