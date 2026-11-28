import Carbon.HIToolbox

/// Phím tắt toàn hệ thống bằng Carbon `RegisterEventHotKey` (không cần quyền Trợ năng).
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    var onPress: (() -> Void)?

    private static let signature: OSType = 0x494E4B4E // 'INKN'
    private var hotKeyRef: EventHotKeyRef?
    private var handlerInstalled = false
    /// Lần `register` gần nhất bị hệ thống từ chối (Cài đặt hiện thông báo lỗi).
    private(set) var registrationFailed = false

    private init() {}

    /// `false` khi hệ thống từ chối (thường vì ứng dụng khác đã giữ tổ hợp này).
    func register(keyCode: UInt32, modifiers: UInt32) -> Bool {
        let ok = registerHotKey(keyCode: keyCode, modifiers: modifiers)
        registrationFailed = !ok
        return ok
    }

    private func registerHotKey(keyCode: UInt32, modifiers: UInt32) -> Bool {
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { HotKeyCenter.shared.onPress?() }
                return noErr
            }, 1, &spec, nil, nil)
            guard status == noErr else { return false }
            handlerInstalled = true
        }
        if let ref = hotKeyRef { UnregisterEventHotKey(ref); hotKeyRef = nil }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else { return false }
        hotKeyRef = ref
        return true
    }
}
