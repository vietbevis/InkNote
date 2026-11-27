import CoreGraphics

/// Nhóm tuỳ chọn hiển thị trong bảng công cụ nổi, theo công cụ đang chọn.
public enum ToolOptionSection: String, Sendable, Equatable {
    case shapeKind, colors, widths, penStyle, pressure, straighten, eraserMode, eraserSize, textSize, textStyle, textHighlight, textAlign, hint, recolor, duplicate, delete
}

/// Logic thuần của thanh tuỳ chọn theo ngữ cảnh: công cụ nào hiện nhóm nào, các mức độ dày, dòng gợi ý.
public enum ToolOptionsModel {
    public static func sections(for tool: Tool, hasSelection: Bool, selectionHasText: Bool = false) -> [ToolOptionSection] {
        switch tool {
        case .pen: return [.colors, .widths, .pressure]
        case .highlighter: return [.colors, .widths, .straighten]
        case .shape: return [.shapeKind, .colors, .widths, .penStyle]
        case .eraser: return [.eraserMode, .eraserSize]
        case .lasso:
            guard hasSelection else { return [.hint] }
            return selectionHasText
                ? [.recolor, .textSize, .textStyle, .textHighlight, .textAlign, .duplicate, .delete]
                : [.recolor, .duplicate, .delete]
        case .text: return [.colors, .textSize, .textStyle, .textHighlight, .textAlign]
        case .hand: return [.hint]
        }
    }

    /// Mọi bộ tuỳ chọn có thể hiện (mọi công cụ × có/không vùng chọn × có/không hộp chữ), không trùng lặp —
    /// thanh công cụ đo bộ rộng nhất trong số này để quyết định một hàng hay hai hàng.
    public static var allOptionSets: [ToolOptionSet] {
        var out: [ToolOptionSet] = []
        for tool in Tool.allCases {
            for sel in [false, true] {
                for text in [false, true] {
                    let s = ToolOptionSet(tool: tool, sections: sections(for: tool, hasSelection: sel, selectionHasText: text))
                    if !out.contains(s) { out.append(s) }
                }
            }
        }
        return out
    }

    public static func widths(for tool: Tool) -> [CGFloat] {
        switch tool {
        case .pen, .shape: return [1.2, 2, 3.2, 5]
        case .highlighter: return [8, 14, 22]
        default: return []
        }
    }

    public static func hint(for tool: Tool) -> String? {
        switch tool {
        case .lasso: return "Khoanh vùng để chọn nét, ảnh, chữ · kéo để di chuyển"
        case .hand: return "Kéo để cuộn · giữ Space khi đang dùng công cụ khác"
        default: return nil
        }
    }
}

/// Nội dung của viên tuỳ chọn: công cụ + các nhóm đang hiện.
public struct ToolOptionSet: Hashable, Sendable {
    public let tool: Tool
    public let sections: [ToolOptionSection]
    public init(tool: Tool, sections: [ToolOptionSection]) { self.tool = tool; self.sections = sections }
}

/// Bố cục thanh nổi phía trên canvas: chỉ còn viên tuỳ chọn, căn giữa, luôn một hàng. Công cụ nằm ở thanh dọc bên phải.
public enum ToolbarLayout {
    /// Cao một viên (nút 32 + đệm 5 trên/dưới).
    public static let capsuleHeight: CGFloat = 42
    /// Lề trên của thanh trong canvas và khoảng thở dưới thanh (phần trang bắt đầu lộ ra).
    public static let topMargin: CGFloat = 12
    public static let breathing: CGFloat = 10

    /// Dải phía trên canvas bị viên tuỳ chọn che: content inset / cuộn tới trang của sổ tay và `fit` của bảng trắng.
    public static let topInset: CGFloat = topMargin + capsuleHeight + breathing
}
