import Foundation
import CoreGraphics

/// "Ô" độ dày: mỗi kiểu bút, bút dạ quang và công cụ Hình có khoảng độ dày và 3 độ dày yêu thích riêng.
public enum WidthSlot: Hashable, Sendable {
    case pen(PenStyle), highlighter, shape

    /// `nil` với công cụ không có độ dày (tẩy, khoanh vùng, chữ, bàn tay).
    public static func slot(for tool: Tool, penStyle: PenStyle) -> WidthSlot? {
        switch tool {
        case .pen: return .pen(penStyle)
        case .highlighter: return .highlighter
        case .shape: return .shape
        default: return nil
        }
    }

    public var range: ClosedRange<CGFloat> {
        self == .highlighter ? 4...40 : 0.5...20
    }

    /// Luôn đúng 3 giá trị, đều nằm trong `range`.
    public var defaultFavourites: [CGFloat] {
        switch self {
        case .pen(.pencil): return [2, 3.2, 5]
        case .highlighter: return [8, 14, 22]
        default: return [1.2, 2, 3.2]
        }
    }

    public var storageID: String {
        switch self {
        case .pen(let s): return "pen.\(s.rawValue)"
        case .highlighter: return "highlighter"
        case .shape: return "shape"
        }
    }

    /// Kẹp vào `range`, làm tròn 0,1; không hữu hạn → cận dưới.
    public func normalized(_ w: CGFloat) -> CGFloat {
        guard w.isFinite else { return range.lowerBound }
        let c = min(max(w, range.lowerBound), range.upperBound)
        return (c * 10).rounded() / 10
    }

    /// Cùng quy tắc với các chấm hiện tại: lệch dưới 0,01.
    public static func isFavourite(_ w: CGFloat, in favourites: [CGFloat]) -> Bool {
        favourites.contains { abs(w - $0) < 0.01 }
    }

    /// Chuỗi hiển thị một độ dày (pt, không kèm đơn vị): làm tròn 0,1, dấu phẩy thập phân, bỏ số 0 thừa ("1,2", "20").
    public static func display(_ w: CGFloat) -> String {
        let r = (Double(w) * 10).rounded() / 10
        return String(format: "%g", r).replacingOccurrences(of: ".", with: ",")
    }

    /// Đường kính chấm (pt) của một độ dày: một đường cong trơn, tăng ngặt, tiệm cận 18 (không bao giờ đạt).
    public static func dotDiameter(forWidth w: CGFloat) -> CGFloat {
        let x = max(w, 0)
        return 3 + 15 * x / (x + 5)
    }
}
