import Foundation

/// Số trang người dùng gõ vào viên số trang → chỉ số trang (0-based) đã kẹp vào phạm vi hợp lệ.
public enum PageNumberInput {
    /// Số chữ số tối đa cho phép gõ.
    public static let maxLength = 5

    /// Giữ lại chữ số ASCII, cắt còn `maxLength`.
    public static func sanitized(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0.value >= 48 && $0.value <= 57 }.prefix(maxLength).map(Character.init))
    }

    /// Chỉ số trang 0-based, kẹp vào `0...pageCount-1`; nil nếu không có chữ số hoặc `pageCount <= 0`.
    public static func target(from text: String, pageCount: Int) -> Int? {
        let digits = sanitized(text)
        guard pageCount > 0, !digits.isEmpty, let n = Int(digits) else { return nil }
        return min(max(n - 1, 0), pageCount - 1)
    }
}
