import Foundation

/// Một nút trên thanh công cụ dọc: mỗi kiểu bút một nút, bút dạ quang và các công cụ còn lại.
public enum RailItem: Hashable, Sendable {
    case pen(PenStyle)
    case highlighter
    case tool(Tool)

    /// Nhóm bút (trên cùng), theo thứ tự hiển thị.
    public static let pens: [RailItem] = [.pen(.fountain), .pen(.pencil), .highlighter, .pen(.dashed), .pen(.ballpoint)]
    /// Nhóm công cụ (dưới nhóm bút), theo thứ tự hiển thị.
    public static let tools: [RailItem] = [.tool(.shape), .tool(.eraser), .tool(.lasso), .tool(.text), .tool(.hand)]

    public var title: String {
        switch self {
        case .pen(let s): return s.title
        case .highlighter: return Tool.highlighter.title
        case .tool(let t): return t.title
        }
    }

    public var symbol: String {
        switch self {
        case .pen(let s): return s.symbol
        case .highlighter: return Tool.highlighter.symbol
        case .tool(let t): return t.symbol
        }
    }

    /// Phím tắt một ký tự; mỗi kiểu bút có phím riêng (`PenStyle.key`).
    public var shortcut: String? {
        switch self {
        case .pen(let s): return s.key
        case .highlighter: return Tool.highlighter.key
        case .tool(let t): return t.key
        }
    }

    public var tooltip: String {
        guard let shortcut else { return title }
        return "\(title)  \(shortcut.uppercased())"
    }

    /// Nút tương ứng với công cụ đang chọn của trình soạn thảo.
    public static func current(tool: Tool, penStyle: PenStyle) -> RailItem {
        switch tool {
        case .pen: return .pen(penStyle)
        case .highlighter: return .highlighter
        default: return .tool(tool)
        }
    }
}
