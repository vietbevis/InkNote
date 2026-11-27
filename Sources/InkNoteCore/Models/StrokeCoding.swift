import Foundation

/// Mã hoá nét.
/// - Định dạng mới: khoá `"p"` = `Data` các bộ ba Float32 little-endian (x, y, pressure) — JSONEncoder ghi base64.
/// - Định dạng cũ: khoá `"pts"` = `[Float]` phẳng (x, y, pressure, …). Vẫn đọc được.
extension Stroke: Codable {
    private enum CodingKeys: String, CodingKey { case id, kind, color, width, p, pts, st }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let pts: [InkPoint]
        if let data = try c.decodeIfPresent(Data.self, forKey: .p) {
            pts = Stroke.decodePacked(data)
        } else {
            let flat = try c.decode([Float].self, forKey: .pts)
            var out: [InkPoint] = []
            out.reserveCapacity(flat.count / 3)
            var i = 0
            while i + 2 < flat.count {
                out.append(InkPoint(x: CGFloat(flat[i]), y: CGFloat(flat[i + 1]), pressure: CGFloat(flat[i + 2])))
                i += 3
            }
            pts = out
        }
        self.init(id: try c.decode(UUID.self, forKey: .id),
                  kind: try c.decode(StrokeKind.self, forKey: .kind),
                  color: try c.decode(RGBA.self, forKey: .color),
                  width: try c.decode(CGFloat.self, forKey: .width),
                  points: pts,
                  style: try c.decodeIfPresent(PenStyle.self, forKey: .st) ?? .ballpoint)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(color, forKey: .color)
        try c.encode(width, forKey: .width)
        try c.encode(Stroke.encodePacked(points), forKey: .p)
        if style != .ballpoint { try c.encode(style, forKey: .st) }
    }

    static func encodePacked(_ points: [InkPoint]) -> Data {
        var bytes = [UInt8]()
        bytes.reserveCapacity(points.count * 12)
        @inline(__always) func put(_ f: Float) {
            let v = f.bitPattern
            bytes.append(UInt8(truncatingIfNeeded: v))
            bytes.append(UInt8(truncatingIfNeeded: v >> 8))
            bytes.append(UInt8(truncatingIfNeeded: v >> 16))
            bytes.append(UInt8(truncatingIfNeeded: v >> 24))
        }
        for p in points { put(Float(p.x)); put(Float(p.y)); put(Float(p.pressure)) }
        return Data(bytes)
    }

    static func decodePacked(_ data: Data) -> [InkPoint] {
        let n = data.count / 12
        var out: [InkPoint] = []
        out.reserveCapacity(n)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            @inline(__always) func get(_ off: Int) -> Float {
                let v = UInt32(raw[off]) | UInt32(raw[off + 1]) << 8 | UInt32(raw[off + 2]) << 16 | UInt32(raw[off + 3]) << 24
                return Float(bitPattern: v)
            }
            for i in 0..<n {
                let o = i * 12
                out.append(InkPoint(x: CGFloat(get(o)), y: CGFloat(get(o + 4)), pressure: CGFloat(get(o + 8))))
            }
        }
        return out
    }
}
