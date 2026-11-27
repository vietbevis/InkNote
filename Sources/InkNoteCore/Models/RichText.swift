import Foundation

public struct TextStyle: Codable, Hashable, Sendable {
    public var fontSize: CGFloat
    public var bold: Bool
    public var italic: Bool
    public var underline: Bool
    public var color: RGBA
    /// Màu tô nền phía sau đoạn chữ (như bút dạ quang); nil = không tô.
    public var highlight: RGBA?
    public init(fontSize: CGFloat, bold: Bool = false, italic: Bool = false, underline: Bool = false, color: RGBA,
                highlight: RGBA? = nil) {
        self.fontSize = fontSize; self.bold = bold; self.italic = italic; self.underline = underline; self.color = color
        self.highlight = highlight
    }

    private enum CodingKeys: String, CodingKey { case fontSize, bold, italic, underline, color, highlight }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        fontSize = try c.decode(CGFloat.self, forKey: .fontSize)
        bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        underline = try c.decodeIfPresent(Bool.self, forKey: .underline) ?? false
        color = try c.decode(RGBA.self, forKey: .color)
        highlight = try c.decodeIfPresent(RGBA.self, forKey: .highlight)
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(fontSize, forKey: .fontSize)
        try c.encode(bold, forKey: .bold)
        try c.encode(italic, forKey: .italic)
        try c.encode(underline, forKey: .underline)
        try c.encode(color, forKey: .color)
        try c.encodeIfPresent(highlight, forKey: .highlight)
    }
}

public struct TextRun: Codable, Hashable, Sendable {
    public var length: Int
    public var style: TextStyle
    public init(length: Int, style: TextStyle) { self.length = length; self.style = style }
}

public enum TextAlign: String, Codable, Sendable, CaseIterable { case left, center, right }

public enum TextStyleChange: Equatable, Sendable {
    /// `highlight`: tô nền theo đoạn. Cùng màu đang phủ cả đoạn → bỏ tô; nil → bỏ tô.
    /// (Nền cả hộp `fill` chỉ còn được đọc/vẽ cho file cũ, không còn lệnh nào tạo ra.)
    case fontSize(CGFloat), fontSizeStep(Int), bold, italic, underline, color(RGBA), highlight(RGBA?), align(TextAlign)
}

/// Trạng thái tô nền của một vùng: không tô, một màu, hay nhiều màu / chỗ có chỗ không.
public enum MixedHighlight: Equatable, Sendable {
    case off, uniform(RGBA), mixed
    public init(_ c: RGBA?) { self = c.map { .uniform($0) } ?? .off }
    public var color: RGBA? { if case .uniform(let c) = self { return c }; return nil }
}

public struct MixedTextStyle: Equatable, Sendable {
    public var fontSize: CGFloat?
    public var bold: Bool
    public var italic: Bool
    public var underline: Bool
    public var color: RGBA?
    public var highlight: MixedHighlight
    public init(fontSize: CGFloat? = nil, bold: Bool = false, italic: Bool = false, underline: Bool = false, color: RGBA? = nil,
                highlight: MixedHighlight = .off) {
        self.fontSize = fontSize; self.bold = bold; self.italic = italic; self.underline = underline; self.color = color
        self.highlight = highlight
    }
}

extension TextContent {
    public static let fontSizeSteps: [CGFloat] = [10, 12, 14, 16, 18, 20, 24, 28, 32, 40, 48, 64]

    public var baseStyle: TextStyle {
        get { TextStyle(fontSize: fontSize, bold: bold, italic: italic, underline: underline, color: color, highlight: highlight) }
        set { fontSize = newValue.fontSize; bold = newValue.bold; italic = newValue.italic
              underline = newValue.underline; color = newValue.color; highlight = newValue.highlight }
    }

    /// Phóng cỡ chữ của kiểu cơ sở và của từng run (tối thiểu 4); mọi thuộc tính khác giữ nguyên.
    public func scaledFontSizes(by s: CGFloat) -> TextContent {
        var out = self
        out.fontSize = max(4, fontSize * s)
        if var rs = out.runs {
            for i in rs.indices { rs[i].style.fontSize = max(4, rs[i].style.fontSize * s) }
            out.runs = rs
        }
        return out
    }

    public func effectiveRuns() -> [TextRun] {
        let n = (string as NSString).length
        if n == 0 { return [] }
        return runs ?? [TextRun(length: n, style: baseStyle)]
    }

    /// Đưa runs về bất biến: tổng độ dài == UTF-16 của chuỗi, không run rỗng, run liền nhau khác kiểu.
    /// Một run duy nhất trùng kiểu cơ sở được thu về `nil` (dạng file cũ).
    public func normalized() -> TextContent {
        var out = self
        let n = (string as NSString).length
        var rs = effectiveRuns().filter { $0.length > 0 }
        if n == 0 { out.runs = nil; return out }
        var total = rs.reduce(0) { $0 + $1.length }
        if rs.isEmpty { rs = [TextRun(length: n, style: baseStyle)]; total = n }
        while total > n, let last = rs.last {
            let cut = min(last.length, total - n)
            rs[rs.count - 1].length -= cut; total -= cut
            if rs[rs.count - 1].length == 0 { rs.removeLast() }
        }
        if total < n { rs[rs.count - 1].length += n - total }
        var merged: [TextRun] = []
        for r in rs {
            if let l = merged.last, l.style == r.style { merged[merged.count - 1].length += r.length } else { merged.append(r) }
        }
        out.runs = (merged.count == 1 && merged[0].style == baseStyle) ? nil : merged
        return out
    }

    private func clamp(_ r: NSRange?) -> NSRange {
        let n = (string as NSString).length
        guard let r, r.location != NSNotFound else { return NSRange(location: 0, length: n) }
        let loc = min(max(r.location, 0), n)
        return NSRange(location: loc, length: min(max(r.length, 0), n - loc))
    }

    public func styles(in range: NSRange?) -> MixedTextStyle {
        let rs = effectiveRuns()
        guard !rs.isEmpty else {
            let b = baseStyle
            return MixedTextStyle(fontSize: b.fontSize, bold: b.bold, italic: b.italic, underline: b.underline, color: b.color,
                                  highlight: MixedHighlight(b.highlight))
        }
        let r = clamp(range)
        var picked: [TextStyle] = []
        if r.length == 0 {   // con trỏ: lấy kiểu của ký tự đứng trước
            let probe = max(r.location - 1, 0)
            var pos = 0
            for run in rs { if probe < pos + run.length { picked = [run.style]; break }; pos += run.length }
        } else {
            var pos = 0
            for run in rs {
                if pos < NSMaxRange(r) && pos + run.length > r.location { picked.append(run.style) }
                pos += run.length
            }
        }
        guard let f = picked.first else { return styles(in: NSRange(location: 0, length: 0)) }
        return MixedTextStyle(
            fontSize: picked.allSatisfy { $0.fontSize == f.fontSize } ? f.fontSize : nil,
            bold: picked.allSatisfy(\.bold), italic: picked.allSatisfy(\.italic), underline: picked.allSatisfy(\.underline),
            color: picked.allSatisfy { $0.color == f.color } ? f.color : nil,
            highlight: picked.allSatisfy { $0.highlight == f.highlight } ? MixedHighlight(f.highlight) : .mixed)
    }

    /// Cỡ chữ gốc (đơn vị trang) từ cỡ hiển thị `screenSize` ở hệ số `zoom`, làm tròn 0.01 để tránh sai số float
    /// (14·0.3/0.3 = 14.000000000000002 làm nút cỡ chữ −/+ đứng yên).
    public static func logicalSize(screenSize: CGFloat, zoom: CGFloat) -> CGFloat {
        guard zoom > 0 else { return screenSize }
        return (screenSize / zoom * 100).rounded() / 100
    }

    /// Cỡ hiển thị sau một bước −/+ (cho chữ gõ tiếp khi không bôi đen).
    public static func steppedScreenSize(screenSize: CGFloat, zoom: CGFloat, direction: Int) -> CGFloat {
        step(logicalSize(screenSize: screenSize, zoom: zoom), direction) * zoom
    }

    private static func step(_ size: CGFloat, _ d: Int) -> CGFloat {
        let s = fontSizeSteps
        if d > 0 { return s.first(where: { $0 > size }) ?? size }
        if d < 0 { return s.last(where: { $0 < size }) ?? size }
        return size
    }

    public func applying(_ change: TextStyleChange, to range: NSRange?) -> TextContent {
        var out = self
        switch change {
        case .align(let a): out.align = a; return out.normalized()
        default: break
        }
        let r = clamp(range)
        if range != nil && r.length == 0 { return normalized() }
        let current = toggleState(in: range)
        let on: Bool = {
            switch change {
            case .bold: return !current.bold
            case .italic: return !current.italic
            case .underline: return !current.underline
            default: return true
            }
        }()
        // Tô nền: cùng màu đang phủ cả vùng → bỏ tô; nil → bỏ tô; còn lại → tô màu đó.
        let newHighlight: RGBA? = {
            guard case .highlight(let c) = change, let c else { return nil }
            return current.highlight == .uniform(c) ? nil : c
        }()
        return applying(change, to: range, on: on, highlight: newHighlight)
    }

    /// Trạng thái mà các lệnh bật/tắt (B/I/U, tô nền) dựa vào để quyết định bật hay tắt.
    private func toggleState(in range: NSRange?) -> MixedTextStyle {
        let r = clamp(range)
        return styles(in: range == nil && (string as NSString).length == 0 ? nil : r)
    }

    /// Áp một lệnh cho nhiều hộp cùng lúc (lasso chọn nhiều hộp chữ): bật/tắt quyết định MỘT lần cho cả nhóm —
    /// mọi hộp đều đang bật → tắt hết, còn lại → bật hết; tô nền: mọi hộp đều tô đúng màu c → bỏ tô, còn lại → tô c.
    /// (Quyết định riêng từng hộp thì hộp đang bật bị tắt, hộp đang tắt bị bật → các hộp đổi chỗ kiểu cho nhau.)
    public static func applying(_ change: TextStyleChange, toAll boxes: [TextContent]) -> [TextContent] {
        let states = boxes.map { $0.toggleState(in: nil) }
        let on: Bool = {
            switch change {
            case .bold: return !states.allSatisfy(\.bold)
            case .italic: return !states.allSatisfy(\.italic)
            case .underline: return !states.allSatisfy(\.underline)
            default: return true
            }
        }()
        let highlight: RGBA? = {
            guard case .highlight(let c) = change, let c else { return nil }
            return states.allSatisfy { $0.highlight == .uniform(c) } ? nil : c
        }()
        return boxes.map { box in
            if case .align = change { return box.applying(change, to: nil) }
            return box.applying(change, to: nil, on: on, highlight: highlight)
        }
    }

    /// Áp `change` với giá trị bật/tắt (`on`) và màu tô (`highlight`) đã quyết định sẵn.
    private func applying(_ change: TextStyleChange, to range: NSRange?, on: Bool, highlight newHighlight: RGBA?) -> TextContent {
        var out = self
        let whole = range == nil
        let r = clamp(range)
        func mutate(_ s: inout TextStyle) {
            switch change {
            case .fontSize(let v): s.fontSize = v
            case .fontSizeStep(let d): s.fontSize = Self.step(s.fontSize, d)
            case .bold: s.bold = on
            case .italic: s.italic = on
            case .underline: s.underline = on
            case .color(let c): s.color = c
            case .highlight: s.highlight = newHighlight
            case .align: break
            }
        }
        // tách run tại biên vùng chọn rồi áp kiểu
        var result: [TextRun] = []
        var pos = 0
        for run in effectiveRuns() {
            let a = pos, b = pos + run.length
            pos = b
            let lo = max(a, r.location), hi = min(b, NSMaxRange(r))
            if lo >= hi { result.append(run); continue }
            if lo > a { result.append(TextRun(length: lo - a, style: run.style)) }
            var s = run.style; mutate(&s)
            result.append(TextRun(length: hi - lo, style: s))
            if hi < b { result.append(TextRun(length: b - hi, style: run.style)) }
        }
        out.runs = result
        if whole {
            var b = baseStyle; mutate(&b)
            out.baseStyle = b
        }
        return out.normalized()
    }
}

extension TextContent {
    /// Khung mới khi kéo tay nắm góc dưới-phải từ `dragFrom` tới `to` (dùng chung cho lasso và khi đang soạn):
    /// rộng ≥ 24; cao = cao gốc + dy nhưng không dưới chiều cao nội dung ở bề rộng mới (`contentHeight(w)`).
    public static func resizedFrame(original: CGRect, dragFrom: CGPoint, to p: CGPoint,
                                    contentHeight: (CGFloat) -> CGFloat) -> CGRect {
        let w = max(24, original.width + (p.x - dragFrom.x))
        let h = max(contentHeight(w), original.height + (p.y - dragFrom.y))
        return CGRect(x: original.minX, y: original.minY, width: w, height: h)
    }

    public func resizedFrame(original: CGRect, dragFrom: CGPoint, to p: CGPoint) -> CGRect {
        Self.resizedFrame(original: original, dragFrom: dragFrom, to: p) { TextMetrics.contentHeight(self, width: $0) }
    }

    /// Khung hợp lệ của hộp: rộng ≥ 24, cao ≥ chiều cao nội dung ở bề rộng đó (giữ chiều cao lớn hơn do người dùng kéo).
    public func fittedFrame(_ frame: CGRect) -> CGRect {
        let w = max(24, frame.width)
        return CGRect(x: frame.minX, y: frame.minY, width: w, height: max(frame.height, TextMetrics.contentHeight(self, width: w)))
    }
}
