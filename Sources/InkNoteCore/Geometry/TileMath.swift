import CoreGraphics
import Foundation

/// Khoá tile của bảng trắng: mức chi tiết + chỉ số ô (có thể âm).
public struct TileKey: Hashable, Sendable, CustomStringConvertible {
    public let level: Int
    public let tx: Int
    public let ty: Int
    public init(level: Int, tx: Int, ty: Int) { self.level = level; self.tx = tx; self.ty = ty }
    public var description: String { "L\(level)(\(tx),\(ty))" }
}

/// Toán học lưới tile: tile luôn 512 px và phủ `256 / 2^level` point thế giới (mật độ 2·2^level px/pt).
public enum TileMath {
    public static let tilePixels = 512
    public static let minLevel = -6
    public static let maxLevel = 3

    /// Mức nhỏ nhất mà tile không bị phóng to khi hiển thị: ceil(log2(zoom·backing/2)), kẹp −6…3.
    public static func level(forZoom z: CGFloat, backingScale: CGFloat) -> Int {
        let d = z * max(backingScale, 0.1) / 2
        guard d.isFinite, d > 0 else { return 0 }
        let l = Int(ceil(log2(d) - 1e-9))
        return min(max(l, minLevel), maxLevel)
    }

    public static func tileWorldSize(level: Int) -> CGFloat {
        256 / pow(2, CGFloat(level))
    }

    /// Số pixel trên một point thế giới của tile ở `level`.
    public static func pixelDensity(level: Int) -> CGFloat {
        CGFloat(tilePixels) / tileWorldSize(level: level)
    }

    /// Các tile (không trùng, hàng trước) phủ kín `r`; mọi tile đều giao `r`.
    /// Rect rỗng/vô hạn hoặc cần quá nhiều tile (> 65 536) → [].
    public static func tiles(covering r: CGRect, level: Int) -> [TileKey] {
        guard !r.isNull, !r.isInfinite,
              r.minX.isFinite, r.minY.isFinite, r.maxX.isFinite, r.maxY.isFinite else { return [] }
        let s = tileWorldSize(level: level)
        let fx0 = floor(r.minX / s), fy0 = floor(r.minY / s)
        let fx1 = max(fx0, ceil(r.maxX / s) - 1), fy1 = max(fy0, ceil(r.maxY / s) - 1)
        guard abs(fx0) < 1e15, abs(fy0) < 1e15, abs(fx1) < 1e15, abs(fy1) < 1e15 else { return [] }
        let x0 = Int(fx0), y0 = Int(fy0), x1 = Int(fx1), y1 = Int(fy1)
        guard (x1 - x0 + 1) * (y1 - y0 + 1) <= 65_536 else { return [] }
        var out: [TileKey] = []
        out.reserveCapacity((x1 - x0 + 1) * (y1 - y0 + 1))
        for ty in y0...y1 {
            for tx in x0...x1 { out.append(TileKey(level: level, tx: tx, ty: ty)) }
        }
        return out
    }

    public static func worldRect(of k: TileKey) -> CGRect {
        let s = tileWorldSize(level: k.level)
        return CGRect(x: CGFloat(k.tx) * s, y: CGFloat(k.ty) * s, width: s, height: s)
    }
}
