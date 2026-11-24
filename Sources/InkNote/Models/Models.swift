import AppKit
import Foundation

// MARK: - Color

struct RGBA: Codable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? NSColor.black
        self.init(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
    }

    var nsColor: NSColor { NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)) }
    var cgColor: CGColor { CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a)) }
    func withAlpha(_ alpha: Double) -> RGBA { RGBA(r, g, b, alpha) }

    static let white = RGBA(1, 1, 1)
    static let cream = RGBA(1, 0.98, 0.92)
    static let paperGray = RGBA(0.95, 0.95, 0.95)
    static let ink = RGBA(0.11, 0.11, 0.13)

    static let penPalette: [RGBA] = [
        .ink,
        RGBA(0.12, 0.36, 0.85),
        RGBA(0.86, 0.20, 0.20),
        RGBA(0.10, 0.55, 0.30),
        RGBA(0.50, 0.25, 0.75),
        RGBA(0.95, 0.50, 0.10),
    ]

    static let highlighterPalette: [RGBA] = [
        RGBA(1.00, 0.92, 0.25),
        RGBA(0.55, 0.93, 0.45),
        RGBA(1.00, 0.55, 0.78),
        RGBA(0.50, 0.80, 1.00),
        RGBA(1.00, 0.72, 0.35),
    ]
}

// MARK: - Ink

struct InkPoint: Hashable {
    var x: CGFloat
    var y: CGFloat
    /// Hệ số độ dày tại điểm này (1 = độ dày gốc), đã qua PressureCurve khi ghi nét.
    var pressure: CGFloat
    var cg: CGPoint { CGPoint(x: x, y: y) }
}

enum StrokeKind: String, Codable {
    case pen, highlighter
}

struct Stroke: Identifiable {
    var id: UUID
    var kind: StrokeKind
    var color: RGBA
    var width: CGFloat
    private(set) var points: [InkPoint]
    private(set) var bounds: CGRect

    init(id: UUID = UUID(), kind: StrokeKind, color: RGBA, width: CGFloat, points: [InkPoint]) {
        self.id = id
        self.kind = kind
        self.color = color
        self.width = width
        self.points = points
        self.bounds = Stroke.computeBounds(points, width: width)
    }

    static func computeBounds(_ pts: [InkPoint], width: CGFloat) -> CGRect {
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
    func translated(by d: CGSize) -> Stroke {
        Stroke(kind: kind, color: color, width: width,
               points: points.map { InkPoint(x: $0.x + d.width, y: $0.y + d.height, pressure: $0.pressure) })
    }
}

extension Stroke: Codable {
    private enum CodingKeys: String, CodingKey { case id, kind, color, width, pts }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let flat = try c.decode([Float].self, forKey: .pts)
        var pts: [InkPoint] = []
        pts.reserveCapacity(flat.count / 3)
        var i = 0
        while i + 2 < flat.count {
            pts.append(InkPoint(x: CGFloat(flat[i]), y: CGFloat(flat[i + 1]), pressure: CGFloat(flat[i + 2])))
            i += 3
        }
        self.init(id: try c.decode(UUID.self, forKey: .id),
                  kind: try c.decode(StrokeKind.self, forKey: .kind),
                  color: try c.decode(RGBA.self, forKey: .color),
                  width: try c.decode(CGFloat.self, forKey: .width),
                  points: pts)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(color, forKey: .color)
        try c.encode(width, forKey: .width)
        var flat: [Float] = []
        flat.reserveCapacity(points.count * 3)
        for p in points {
            flat.append(Float(p.x)); flat.append(Float(p.y)); flat.append(Float(p.pressure))
        }
        try c.encode(flat, forKey: .pts)
    }
}

// MARK: - Page

enum PaperStyle: String, Codable, CaseIterable, Identifiable {
    case blank, lined, grid, dotted, cornell
    var id: String { rawValue }
    var title: String {
        switch self {
        case .blank: return "Trơn"
        case .lined: return "Kẻ ngang"
        case .grid: return "Ô vuông"
        case .dotted: return "Chấm"
        case .cornell: return "Cornell"
        }
    }
}

enum PageSizePreset: String, CaseIterable, Identifiable {
    case a4Portrait, a4Landscape, a5Portrait, letter
    var id: String { rawValue }
    var size: CGSize {
        switch self {
        case .a4Portrait: return CGSize(width: 595, height: 842)
        case .a4Landscape: return CGSize(width: 842, height: 595)
        case .a5Portrait: return CGSize(width: 420, height: 595)
        case .letter: return CGSize(width: 612, height: 792)
        }
    }
    var title: String {
        switch self {
        case .a4Portrait: return "A4 dọc"
        case .a4Landscape: return "A4 ngang"
        case .a5Portrait: return "A5 dọc"
        case .letter: return "Letter"
        }
    }
}

enum PageBackground: Codable, Hashable {
    case paper(PaperStyle)
    case pdf(asset: String, index: Int)
    case image(asset: String)
}

struct TextContent: Codable, Hashable {
    var string: String
    var fontSize: CGFloat
    var color: RGBA
    var bold: Bool = false
}

enum ElementContent: Codable {
    case image(asset: String)
    case text(TextContent)
}

struct PageElement: Identifiable, Codable {
    var id: UUID = UUID()
    var frame: CGRect
    var content: ElementContent
}

struct Page: Identifiable, Codable {
    var id: UUID = UUID()
    var size: CGSize
    var background: PageBackground
    var paperColor: RGBA = .white
    var strokes: [Stroke] = []
    var elements: [PageElement] = []
}

struct Notebook: Identifiable, Codable {
    var id: UUID
    var title: String
    var created: Date
    var modified: Date
    var pages: [Page]
}

struct NotebookMeta: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var modified: Date
    var pageCount: Int
}

// MARK: - Editor state types

enum Tool: String, CaseIterable, Identifiable {
    case pen, highlighter, eraser, lasso, text, hand
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pen: return "Bút"
        case .highlighter: return "Bút dạ quang"
        case .eraser: return "Tẩy"
        case .lasso: return "Chọn (lasso)"
        case .text: return "Chữ"
        case .hand: return "Cuộn"
        }
    }
    var symbol: String {
        switch self {
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser"
        case .lasso: return "lasso"
        case .text: return "textformat"
        case .hand: return "hand.raised"
        }
    }
    /// Phím tắt một ký tự (khi trang đang được focus)
    var key: String {
        switch self {
        case .pen: return "p"
        case .highlighter: return "h"
        case .eraser: return "e"
        case .lasso: return "l"
        case .text: return "t"
        case .hand: return "g"
        }
    }
}

enum EraserMode: String, CaseIterable, Identifiable {
    case stroke, partial
    var id: String { rawValue }
    var title: String { self == .stroke ? "Cả nét" : "Từng phần" }
}

struct InkSelection: Equatable {
    var pageID: UUID
    var strokeIDs: Set<UUID>
    var elementIDs: Set<UUID>
    var allIDs: Set<UUID> { strokeIDs.union(elementIDs) }
}
