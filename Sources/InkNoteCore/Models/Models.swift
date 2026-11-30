import AppKit
import Foundation

// MARK: - Color

public struct RGBA: Codable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    public init(nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? NSColor.black
        self.init(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
    }

    public var nsColor: NSColor { NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)) }
    public var cgColor: CGColor { CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)) }
    public func withAlpha(_ alpha: Double) -> RGBA { RGBA(r, g, b, alpha) }

    public static let white = RGBA(1, 1, 1)
    public static let cream = RGBA(1, 0.98, 0.92)
    public static let paperGray = RGBA(0.95, 0.95, 0.95)
    public static let ink = RGBA(0.11, 0.11, 0.13)

    public static let penPalette: [RGBA] = [
        .ink,
        RGBA(0.12, 0.36, 0.85),
        RGBA(0.86, 0.20, 0.20),
        RGBA(0.10, 0.55, 0.30),
        RGBA(0.50, 0.25, 0.75),
        RGBA(0.95, 0.50, 0.10),
    ]

    public static let highlighterPalette: [RGBA] = [
        RGBA(1.00, 0.92, 0.25),
        RGBA(0.55, 0.93, 0.45),
        RGBA(1.00, 0.55, 0.78),
        RGBA(0.50, 0.80, 1.00),
        RGBA(1.00, 0.72, 0.35),
    ]
}

// MARK: - Ink

public struct InkPoint: Hashable, Sendable {
    public var x: CGFloat
    public var y: CGFloat
    /// Hệ số độ dày tại điểm này (1 = độ dày gốc), đã qua PressureCurve khi ghi nét.
    public var pressure: CGFloat
    public init(x: CGFloat, y: CGFloat, pressure: CGFloat) {
        self.x = x; self.y = y; self.pressure = pressure
    }
    public var cg: CGPoint { CGPoint(x: x, y: y) }
}

public enum StrokeKind: String, Codable, Sendable {
    case pen, highlighter
}

/// Kiểu bút của một nét (chỉ áp dụng cho `.pen`; bút dạ quang luôn là `.ballpoint`).
public enum PenStyle: String, Codable, Sendable, CaseIterable {
    case ballpoint, pencil, fountain, dashed

    /// Giá trị lạ (bản mới hơn thêm kiểu) → `.ballpoint`: mất kiểu, không mất nét hay sổ tay.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PenStyle(rawValue: raw) ?? .ballpoint
    }

    public var title: String {
        switch self {
        case .ballpoint: return "Bút bi"
        case .pencil: return "Bút chì"
        case .fountain: return "Bút máy"
        case .dashed: return "Nét đứt"
        }
    }

    public var symbol: String {
        switch self {
        case .ballpoint: return "pencil.tip"
        case .pencil: return "pencil"
        case .fountain: return "signature"
        case .dashed: return "line.diagonal"   // thanh dọc vẽ nét đứt riêng (ToolRail); đây là dự phòng
        }
    }

    /// Phím tắt một ký tự chọn bút với kiểu này (không trùng `Tool.key`).
    public var key: String {
        switch self {
        case .ballpoint: return "b"
        case .pencil: return "c"
        case .fountain: return "m"
        case .dashed: return "n"
        }
    }
}

public struct Stroke: Identifiable, Sendable {
    public var id: UUID
    public var kind: StrokeKind
    public var color: RGBA
    public var width: CGFloat
    public var style: PenStyle
    public private(set) var points: [InkPoint]
    public private(set) var bounds: CGRect

    public init(id: UUID = UUID(), kind: StrokeKind, color: RGBA, width: CGFloat, points: [InkPoint],
                style: PenStyle = .ballpoint) {
        self.id = id
        self.kind = kind
        self.color = color
        self.width = width
        self.style = style
        self.points = points
        self.bounds = Stroke.computeBounds(points, width: width)
    }

    public static func computeBounds(_ pts: [InkPoint], width: CGFloat) -> CGRect {
        guard let f = pts.first else { return .null }
        var minX = f.x, maxX = f.x, minY = f.y, maxY = f.y
        for p in pts {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let pad = width / 2 + 2
        return CGRect(x: minX - pad, y: minY - pad, width: maxX - minX + pad * 2, height: maxY - minY + pad * 2)
    }

    /// Nét mới (id mới) đã dịch chuyển — id mới để cache hình học không bị lệch.
    public func translated(by d: CGSize) -> Stroke {
        Stroke(kind: kind, color: color, width: width,
               points: points.map { InkPoint(x: $0.x + d.width, y: $0.y + d.height, pressure: $0.pressure) },
               style: style)
    }
}

extension Stroke {
    /// Nét mới (id mới) phóng `s` lần quanh `a`; độ dày phóng theo, tối thiểu 0.5; lực nhấn giữ nguyên.
    public func scaled(by s: CGFloat, about a: CGPoint) -> Stroke {
        let t = SelectionScale(anchor: a, factor: s).transform
        return Stroke(kind: kind, color: color, width: max(0.5, width * s),
                      points: points.map {
                          let q = CGPoint(x: $0.x, y: $0.y).applying(t)
                          return InkPoint(x: q.x, y: q.y, pressure: $0.pressure)
                      }, style: style)
    }
}

/// Phép phóng đồng dạng của vùng chọn: nhân `factor` quanh `anchor`.
public struct SelectionScale: Equatable {
    public var anchor: CGPoint
    public var factor: CGFloat
    public init(anchor: CGPoint, factor: CGFloat) { self.anchor = anchor; self.factor = factor }

    public var transform: CGAffineTransform {
        CGAffineTransform(translationX: anchor.x, y: anchor.y)
            .scaledBy(x: factor, y: factor)
            .translatedBy(x: -anchor.x, y: -anchor.y)
    }

    /// Hệ số nhỏ nhất để cạnh dài của vùng chọn còn ≥ 12 pt (và ≥ `minimum`); không hữu hạn / vùng suy biến → 1.
    /// Sàn không bao giờ vượt 1: vùng đã nhỏ hơn mức tối thiểu chỉ không được thu thêm, không bị ép to lên.
    public static func clampedFactor(_ f: CGFloat, bounds: CGRect, minimum: CGFloat = 0) -> CGFloat {
        let m = max(bounds.width, bounds.height)
        guard f.isFinite, m.isFinite, m > 0 else { return 1 }
        let floor = max(12 / m, minimum.isFinite ? minimum : 0)
        return max(f, min(1, floor))
    }
}

// MARK: - Page

public enum PaperStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case blank, lined, grid, dotted, cornell
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .blank: return "Trơn"
        case .lined: return "Kẻ ngang"
        case .grid: return "Ô vuông"
        case .dotted: return "Chấm"
        case .cornell: return "Cornell"
        }
    }
}

public enum PageSizePreset: String, CaseIterable, Identifiable, Sendable {
    case a4Portrait, a4Landscape, a5Portrait, letter
    public var id: String { rawValue }
    public var size: CGSize {
        switch self {
        case .a4Portrait: return CGSize(width: 595, height: 842)
        case .a4Landscape: return CGSize(width: 842, height: 595)
        case .a5Portrait: return CGSize(width: 420, height: 595)
        case .letter: return CGSize(width: 612, height: 792)
        }
    }
    public var title: String {
        switch self {
        case .a4Portrait: return "A4 dọc"
        case .a4Landscape: return "A4 ngang"
        case .a5Portrait: return "A5 dọc"
        case .letter: return "Letter"
        }
    }
}

public enum PageBackground: Codable, Hashable, Sendable {
    case paper(PaperStyle)
    case pdf(asset: String, index: Int)
    case image(asset: String)
}

public struct TextContent: Codable, Hashable, Sendable {
    public var string: String
    /// `fontSize`, `color`, `bold`, `italic`, `underline` = kiểu cơ sở (vẫn ghi ra để bản cũ đọc được).
    public var fontSize: CGFloat
    public var color: RGBA
    public var bold: Bool = false
    public var italic: Bool = false
    public var underline: Bool = false
    /// Tô nền theo đoạn của kiểu cơ sở (thường nil; dùng cho chữ gõ tiếp ở kiểu mặc định).
    public var highlight: RGBA?
    /// Kiểu theo đoạn (độ dài UTF-16). nil = cả chuỗi một kiểu cơ sở.
    public var runs: [TextRun]?
    /// Nền cả hộp — chỉ còn để đọc/vẽ file cũ; giao diện không còn tạo ra (thay bằng `highlight` theo đoạn).
    public var fill: RGBA?
    public var align: TextAlign = .left

    public init(string: String, fontSize: CGFloat, color: RGBA, bold: Bool = false,
                italic: Bool = false, underline: Bool = false, highlight: RGBA? = nil,
                runs: [TextRun]? = nil, fill: RGBA? = nil, align: TextAlign = .left) {
        self.string = string; self.fontSize = fontSize; self.color = color; self.bold = bold
        self.italic = italic; self.underline = underline; self.highlight = highlight
        self.runs = runs; self.fill = fill; self.align = align
    }

    private enum CodingKeys: String, CodingKey { case string, fontSize, color, bold, italic, underline, highlight, runs, fill, align }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        string = try c.decode(String.self, forKey: .string)
        fontSize = try c.decode(CGFloat.self, forKey: .fontSize)
        color = try c.decode(RGBA.self, forKey: .color)
        bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        underline = try c.decodeIfPresent(Bool.self, forKey: .underline) ?? false
        highlight = try c.decodeIfPresent(RGBA.self, forKey: .highlight)
        runs = try c.decodeIfPresent([TextRun].self, forKey: .runs)
        fill = try c.decodeIfPresent(RGBA.self, forKey: .fill)
        align = try c.decodeIfPresent(TextAlign.self, forKey: .align) ?? .left
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(string, forKey: .string)
        try c.encode(fontSize, forKey: .fontSize)
        try c.encode(color, forKey: .color)
        try c.encode(bold, forKey: .bold)
        if italic { try c.encode(italic, forKey: .italic) }
        if underline { try c.encode(underline, forKey: .underline) }
        try c.encodeIfPresent(highlight, forKey: .highlight)
        try c.encodeIfPresent(runs, forKey: .runs)
        try c.encodeIfPresent(fill, forKey: .fill)
        if align != .left { try c.encode(align, forKey: .align) }
    }
}

public enum ElementContent: Codable, Equatable, Sendable {
    case image(asset: String)
    case text(TextContent)
}

public struct PageElement: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID = UUID()
    public var frame: CGRect
    public var content: ElementContent
    public init(id: UUID = UUID(), frame: CGRect, content: ElementContent) {
        self.id = id; self.frame = frame; self.content = content
    }
}

extension PageElement {
    /// Cùng id; khung phóng quanh `a`, chữ thì phóng cả cỡ chữ.
    public func scaled(by s: CGFloat, about a: CGPoint) -> PageElement {
        var e = self
        e.frame = frame.applying(SelectionScale(anchor: a, factor: s).transform)
        if case .text(let tc) = content {
            let scaledText = tc.scaledFontSizes(by: s)
            e.content = .text(scaledText)
            e.frame = scaledText.fittedFrame(e.frame)
        }
        return e
    }
}

public struct Page: Identifiable, Codable, Sendable {
    public var id: UUID = UUID()
    public var size: CGSize
    public var background: PageBackground
    public var paperColor: RGBA = .white
    public var strokes: [Stroke] = []
    public var elements: [PageElement] = []

    public init(id: UUID = UUID(), size: CGSize, background: PageBackground, paperColor: RGBA = .white,
                strokes: [Stroke] = [], elements: [PageElement] = []) {
        self.id = id; self.size = size; self.background = background; self.paperColor = paperColor
        self.strokes = strokes; self.elements = elements
    }

    /// Kích thước danh nghĩa của trang bảng trắng (chỉ dùng cho thumbnail dự phòng).
    public static let whiteboardNominalSize = CGSize(width: 1600, height: 1000)
}

/// Loại tài liệu: sổ tay nhiều trang hoặc bảng trắng (một "trang" vô hạn).
public enum NotebookKind: String, Codable, Sendable {
    case notebook, whiteboard
}

public struct Notebook: Identifiable, Codable, Sendable {
    public var id: UUID
    public var title: String
    public var created: Date
    public var modified: Date
    public var pages: [Page]
    public var kind: NotebookKind
    /// Chỉ để đọc file cũ: camera nay lưu ở `camera.json` (xem `CameraFile`); editor chuyển trường này sang đó rồi bỏ.
    public var boardCamera: Camera?
    /// Id của bản base hiện tại trong `notebook.json` (mới mỗi lần ghi đầy đủ); `journal.bin` chỉ được replay khi
    /// header của nó mang đúng id này. Chỉ `NotebookIO` đặt/đọc; sổ trong bộ nhớ luôn để nil. Khoá tuỳ chọn → bản cũ vẫn đọc được.
    var journalBase: UUID?

    public var isWhiteboard: Bool { kind == .whiteboard }

    public init(id: UUID, title: String, created: Date, modified: Date, pages: [Page], kind: NotebookKind = .notebook) {
        self.id = id; self.title = title; self.created = created; self.modified = modified
        self.pages = pages; self.kind = kind
    }

    private enum CodingKeys: String, CodingKey { case id, title, created, modified, pages, kind, boardCamera, journalBase }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        created = try c.decode(Date.self, forKey: .created)
        modified = try c.decode(Date.self, forKey: .modified)
        pages = try c.decode([Page].self, forKey: .pages)
        kind = (try? c.decodeIfPresent(NotebookKind.self, forKey: .kind)) ?? .notebook
        boardCamera = try? c.decodeIfPresent(Camera.self, forKey: .boardCamera)
        journalBase = try? c.decodeIfPresent(UUID.self, forKey: .journalBase)
    }
}

public struct NotebookMeta: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var modified: Date
    public var pageCount: Int
    public var kind: NotebookKind

    public init(id: UUID, title: String, modified: Date, pageCount: Int, kind: NotebookKind = .notebook) {
        self.id = id; self.title = title; self.modified = modified; self.pageCount = pageCount; self.kind = kind
    }

    private enum CodingKeys: String, CodingKey { case id, title, modified, pageCount, kind }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        modified = try c.decode(Date.self, forKey: .modified)
        pageCount = try c.decode(Int.self, forKey: .pageCount)
        kind = (try? c.decodeIfPresent(NotebookKind.self, forKey: .kind)) ?? .notebook
    }
}

// MARK: - Editor state types

public enum Tool: String, CaseIterable, Identifiable, Sendable {
    case pen, highlighter, shape, eraser, lasso, text, hand
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .pen: return "Bút"
        case .highlighter: return "Bút dạ quang"
        case .shape: return "Hình"
        case .eraser: return "Tẩy"
        case .lasso: return "Chọn (lasso)"
        case .text: return "Chữ"
        case .hand: return "Cuộn"
        }
    }
    public var symbol: String {
        switch self {
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .shape: return "square.on.circle"
        case .eraser: return "eraser"
        case .lasso: return "lasso"
        case .text: return "textformat"
        case .hand: return "hand.raised"
        }
    }
    /// Phím tắt một ký tự (khi trang đang được focus)
    public var key: String {
        switch self {
        case .pen: return "p"
        case .highlighter: return "h"
        case .shape: return "s"
        case .eraser: return "e"
        case .lasso: return "l"
        case .text: return "t"
        case .hand: return "g"
        }
    }
}

public enum EraserMode: String, CaseIterable, Identifiable, Sendable {
    case stroke, partial
    public var id: String { rawValue }
    public var title: String { self == .stroke ? "Cả nét" : "Từng phần" }
}

public struct InkSelection: Equatable, Sendable {
    public var pageID: UUID
    public var strokeIDs: Set<UUID>
    public var elementIDs: Set<UUID>
    public init(pageID: UUID, strokeIDs: Set<UUID>, elementIDs: Set<UUID>) {
        self.pageID = pageID; self.strokeIDs = strokeIDs; self.elementIDs = elementIDs
    }
    public var allIDs: Set<UUID> { strokeIDs.union(elementIDs) }
}
