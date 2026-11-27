import Foundation

/// HSB và hex trên `RGBA` (cho bảng chọn màu tuỳ chỉnh trong ứng dụng).
extension RGBA {
    /// Sắc độ, độ bão hoà, độ sáng, mỗi giá trị trong 0...1.
    public var hsb: (h: Double, s: Double, b: Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }

    public init(hue: Double, saturation: Double, brightness: Double, alpha: Double = 1) {
        let h = hue - floor(hue)
        let s = min(max(saturation, 0), 1), v = min(max(brightness, 0), 1)
        let i = Int(h * 6) % 6
        let f = h * 6 - floor(h * 6)
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch i {
        case 0: self.init(v, t, p, alpha)
        case 1: self.init(q, v, p, alpha)
        case 2: self.init(p, v, t, alpha)
        case 3: self.init(p, q, v, alpha)
        case 4: self.init(t, p, v, alpha)
        default: self.init(v, p, q, alpha)
        }
    }

    /// `#RRGGBB` hoặc `RRGGBB` (không phân biệt hoa/thường); sai định dạng → nil.
    public init?(hex: String) {
        var t = hex.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") { t.removeFirst() }
        guard t.count == 6, t.allSatisfy({ $0.isASCII && $0.isHexDigit }), let v = UInt32(t, radix: 16) else { return nil }
        self.init(Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    /// Làm tròn về 8 bit mỗi kênh (giữ alpha): kết quả khi kéo HSB trùng đúng màu hex hiển thị.
    public var quantized: RGBA {
        guard let q = RGBA(hex: hex) else { return self }
        return q.withAlpha(a)
    }

    /// `#RRGGBB` chữ hoa (bỏ alpha).
    public var hex: String {
        func c(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }
}
