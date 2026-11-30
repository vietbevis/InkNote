import Foundation
import CoreGraphics

/// Cài đặt bút được nhớ và màu gần đây, dùng chung toàn ứng dụng, lưu trong `UserDefaults`.
/// Test và SNAP luôn truyền `UserDefaults(suiteName:)` riêng — không bao giờ `.standard`.
public final class PenSettingsStore: @unchecked Sendable {
    public static let maxRecentColors = 8

    /// Ứng dụng: `.standard`. Khi chạy dưới XCTest dùng một suite tạm riêng, để test cũ dựng `NotebookEditor`
    /// bằng giá trị mặc định cũng không bao giờ đụng `.standard` của người dùng.
    /// Có nên dùng suite tạm thay vì `.standard`: chạy dưới XCTest, bộ chụp ảnh SNAP (`INKNOTE_SNAPSHOT_DIR`) hoặc
    /// probe lớp vẽ màn hình (`INKNOTE_OVERLAY_PROBE`).
    public static func shouldIsolate(environment: [String: String], xctestLoaded: Bool) -> Bool {
        xctestLoaded || environment["XCTestConfigurationFilePath"] != nil
            || !(environment["INKNOTE_SNAPSHOT_DIR"] ?? "").isEmpty
            || !(environment["INKNOTE_OVERLAY_PROBE"] ?? "").isEmpty
            || !(environment["INKNOTE_SETTINGS_PROBE"] ?? "").isEmpty
            || !(environment["INKNOTE_MENU_PROBE"] ?? "").isEmpty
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
        static let shape = "inknote.pen.shape"
        static let lastStyle = "inknote.pen.last"
        static func style(_ s: PenStyle) -> String { "inknote.pen.style.\(s.rawValue)" }
        static let stabilizer = "inknote.pen.stabilizer"
        static let recent = "inknote.pen.recentColors"
        static func favourites(_ slot: WidthSlot) -> String { "inknote.pen.widthFavourites.\(slot.storageID)" }
    }

    private struct PenRecord: Codable { var color: RGBA; var width: Double; var style: PenStyle }
    private struct StyleRecord: Codable { var color: RGBA; var width: Double }
    private struct ShapeRecord: Codable { var color: RGBA; var width: Double; var style: PenStyle }
    private struct HighlighterRecord: Codable { var color: RGBA; var width: Double }

    public init(defaults: UserDefaults) { self.defaults = defaults }

    private func read<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private func write<T: Encodable>(_ v: T?, _ key: String) {
        if let v, let d = try? JSONEncoder().encode(v) { defaults.set(d, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// Mức làm mượt nét (0...10); `nil` khi chưa từng lưu.
    public var stabilizerLevel: Int? {
        get { defaults.object(forKey: Key.stabilizer) == nil ? nil : defaults.integer(forKey: Key.stabilizer) }
        set { if let newValue { defaults.set(newValue, forKey: Key.stabilizer) } else { defaults.removeObject(forKey: Key.stabilizer) } }
    }

    public var pen: (color: RGBA, width: CGFloat, style: PenStyle)? {
        get { read(PenRecord.self, Key.pen).map { ($0.color, CGFloat($0.width), $0.style) } }
        set { write(newValue.map { PenRecord(color: $0.color, width: Double($0.width), style: $0.style) }, Key.pen) }
    }

    /// Màu và độ dày đã nhớ của riêng một kiểu bút. Chưa có bản ghi riêng mà bản `pen` cũ cùng kiểu → dùng bản cũ.
    public func pen(for style: PenStyle) -> (color: RGBA, width: CGFloat)? {
        if let r = read(StyleRecord.self, Key.style(style)) { return (r.color, CGFloat(r.width)) }
        if let legacy = pen, legacy.style == style { return (legacy.color, legacy.width) }
        return nil
    }

    /// Ghi riêng từng trường của một kiểu bút (gộp vào bản đã lưu, hoặc bản `pen` cũ cùng kiểu).
    public func updatePen(_ style: PenStyle, color: RGBA? = nil, width: CGFloat? = nil,
                          current: (color: RGBA, width: CGFloat)) {
        lock.lock(); defer { lock.unlock() }
        let base = pen(for: style) ?? current
        write(StyleRecord(color: color ?? base.color, width: Double(width ?? base.width)), Key.style(style))
    }

    /// Bút vẽ hình (đường thẳng, hình học).
    public var shape: (color: RGBA, width: CGFloat, style: PenStyle)? {
        get { read(ShapeRecord.self, Key.shape).map { ($0.color, CGFloat($0.width), $0.style) } }
        set { write(newValue.map { ShapeRecord(color: $0.color, width: Double($0.width), style: $0.style) }, Key.shape) }
    }

    public func updateShape(color: RGBA? = nil, width: CGFloat? = nil, style: PenStyle? = nil,
                            current: (color: RGBA, width: CGFloat, style: PenStyle)) {
        lock.lock(); defer { lock.unlock() }
        let base = shape ?? current
        shape = (color ?? base.color, width ?? base.width, style ?? base.style)
    }

    /// Kiểu bút dùng gần nhất; chưa có thì lấy kiểu của bản `pen` cũ.
    public var lastPenStyle: PenStyle? {
        get { read(PenStyle.self, Key.lastStyle) ?? pen?.style }
        set { write(newValue, Key.lastStyle) }
    }

    /// Đặt lại mọi bút theo bút mặc định (mỗi lần mở app): màu của bút mặc định cho mọi kiểu, độ dày chỉ ở kiểu mặc định
    /// (kiểu khác về độ dày có sẵn). Bút dạ quang và màu gần đây giữ nguyên.
    public func resetPens(to pen: DefaultPen) {
        lock.lock(); defer { lock.unlock() }
        for style in PenStyle.allCases {
            let w = style == pen.style ? pen.width : DefaultPen.builtIn.width
            write(StyleRecord(color: pen.color, width: w), Key.style(style))
        }
        lastPenStyle = pen.style
        self.pen = (pen.color, CGFloat(pen.width), pen.style)
        let s = shape
        shape = (pen.color, s?.width ?? 2, s?.style ?? .ballpoint)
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

    /// 3 độ dày yêu thích của một ô. Giá trị đã lưu chỉ được dùng khi đúng 3 số hữu hạn, đều trong khoảng của ô;
    /// ngược lại dùng mặc định.
    public func favouriteWidths(for slot: WidthSlot) -> [CGFloat] {
        guard let raw = defaults.array(forKey: Key.favourites(slot)) as? [Double], raw.count == 3,
              raw.allSatisfy({ $0.isFinite && slot.range.contains(CGFloat($0)) })
        else { return slot.defaultFavourites }
        return raw.map { CGFloat($0) }
    }

    /// Ghi độ dày (đã chuẩn hoá) vào ô yêu thích `index` (0...2); chỉ số khác → bỏ qua.
    public func setFavouriteWidth(_ w: CGFloat, at index: Int, for slot: WidthSlot) {
        guard (0...2).contains(index) else { return }
        lock.lock(); defer { lock.unlock() }
        var list = favouriteWidths(for: slot)
        list[index] = slot.normalized(w)
        defaults.set(list.map { Double($0) }, forKey: Key.favourites(slot))
    }
}
