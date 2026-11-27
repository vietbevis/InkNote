import CoreGraphics

/// Nhóm tuỳ chọn hiển thị trong bảng công cụ nổi, theo công cụ đang chọn.
public enum ToolOptionSection: String, Sendable, Equatable {
    case shapeKind, colors, widths, penStyle, favorites, pressure, straighten, eraserMode, eraserSize, textSize, textStyle, textHighlight, textAlign, hint, recolor, duplicate, delete
}

/// Logic thuần của thanh tuỳ chọn theo ngữ cảnh: công cụ nào hiện nhóm nào, các mức độ dày, dòng gợi ý.
public enum ToolOptionsModel {
    public static func sections(for tool: Tool, hasSelection: Bool, selectionHasText: Bool = false) -> [ToolOptionSection] {
        switch tool {
        case .pen: return [.favorites, .colors, .widths, .penStyle, .pressure]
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

public enum ToolbarRows: Sendable, Equatable {
    /// Công cụ và tuỳ chọn cùng một hàng.
    case one
    /// Viên công cụ ở trên, viên tuỳ chọn ở dưới.
    case two
}

/// Bố cục thanh công cụ nổi: một hàng khi bề rộng có sẵn chứa được viên công cụ + bộ tuỳ chọn RỘNG NHẤT của mọi
/// công cụ, ngược lại hai hàng. Chỉ phụ thuộc bề rộng → đổi công cụ không bao giờ làm thanh nhảy giữa một và hai
/// hàng (và không xê dịch nội dung trang).
public enum ToolbarLayout {
    /// Khoảng cách giữa viên công cụ và viên tuỳ chọn (ngang khi một hàng, dọc khi hai hàng).
    public static let spacing: CGFloat = 8
    /// Lề hai bên tối thiểu giữa thanh và mép canvas.
    public static let sideMargin: CGFloat = 16
    /// Đang hai hàng phải rộng hơn ngưỡng chừng này mới về một hàng: kéo cửa sổ quanh ngưỡng không nhấp nháy.
    public static let hysteresis: CGFloat = 24
    /// Cao một viên (nút 32 + đệm 5 trên/dưới).
    public static let capsuleHeight: CGFloat = 42
    /// Lề trên của thanh trong canvas và khoảng thở dưới thanh (phần trang bắt đầu lộ ra).
    public static let topMargin: CGFloat = 12
    public static let breathing: CGFloat = 10

    public static func requiredWidth(tools: CGFloat, widestOptions: CGFloat) -> CGFloat {
        tools + spacing + widestOptions + 2 * sideMargin
    }

    /// `current`: chế độ đang dùng (nil = lần đầu). Chưa đo được (bề rộng 0) → hai hàng.
    public static func rows(available: CGFloat, tools: CGFloat, widestOptions: CGFloat, current: ToolbarRows?) -> ToolbarRows {
        guard tools > 0, widestOptions > 0 else { return .two }
        let need = requiredWidth(tools: tools, widestOptions: widestOptions)
        switch current {
        case .two: return available >= need + hysteresis ? .one : .two
        case .one, nil: return available >= need ? .one : .two
        }
    }

    /// Dải phía trên canvas bị thanh nổi che: content inset / cuộn tới trang của sổ tay và `fit` của bảng trắng.
    public static func topInset(_ rows: ToolbarRows) -> CGFloat {
        switch rows {
        case .one: return topMargin + capsuleHeight + breathing
        case .two: return topMargin + 2 * capsuleHeight + spacing + breathing
        }
    }
}
