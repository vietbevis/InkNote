import CoreGraphics

/// Nhóm tuỳ chọn hiển thị trong bảng công cụ nổi, theo công cụ đang chọn.
public enum ToolOptionSection: String, Sendable, Equatable {
    case colors, widths, pressure, straighten, eraserMode, eraserSize, textSize, textStyle, textHighlight, textAlign, hint, recolor, duplicate, delete
}

/// Logic thuần của thanh tuỳ chọn theo ngữ cảnh: công cụ nào hiện nhóm nào, các mức độ dày, dòng gợi ý.
public enum ToolOptionsModel {
    public static func sections(for tool: Tool, hasSelection: Bool, selectionHasText: Bool = false) -> [ToolOptionSection] {
        switch tool {
        case .pen: return [.colors, .widths, .pressure]
        case .highlighter: return [.colors, .widths, .straighten]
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

    public static func widths(for tool: Tool) -> [CGFloat] {
        switch tool {
        case .pen: return [1.2, 2, 3.2, 5]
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
