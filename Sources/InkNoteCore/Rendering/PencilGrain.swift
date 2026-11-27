import CoreGraphics
import Foundation

/// Hạt bút chì: một trường nhiễu tuần hoàn, sinh một lần từ hạt giống cố định, neo theo toạ độ TRANG
/// (texel (i, j) luôn phủ đúng ô trang [i/d, (i+1)/d) × [j/d, (j+1)/d), d = `density`).
///
/// Vẽ bằng `clip(to:mask:)` với một mặt nạ xám dựng cho đúng vùng cần vẽ (không dùng blend mode
/// Porter-Duff: ngữ cảnh PDF bỏ qua chúng). Mặt nạ luôn bắt đầu ở lưới texel của trang nên mọi lần vẽ,
/// mọi ô bảng trắng, PNG/PDF xuất ra và thumbnail đều lấy cùng texel cho cùng điểm trang → không đổi hạt
/// khi cuộn, không lộ đường ghép ô.
enum PencilGrain {
    /// Texel trên một point trang.
    static let density: CGFloat = 2
    /// Chu kỳ của trường nhiễu, tính bằng texel (64 pt trang).
    static let period = 128
    /// Thu nhỏ hơn mức này (pixel thiết bị / point trang) thì hạt nhỏ hơn nửa pixel, nhìn không ra:
    /// vẽ đặc với độ mờ trung bình của hạt (cùng độ đậm tổng thể, không tốn mặt nạ).
    static let minDeviceScale: CGFloat = 1
    /// Lề texel quanh vùng vẽ để bộ lọc lấy mẫu ảnh không chạm mép mặt nạ.
    static let margin = 4
    /// Mép mặt nạ canh theo bội số texel này của lưới trang: khi CG thu nhỏ ảnh (gộp texel theo cặp, theo 4…)
    /// thì cách gộp tính từ gốc ảnh — gốc canh lưới thô → cùng cách gộp ở mọi ô / mọi vùng vẽ.
    static let align = 32

    /// Mức giữ mực của từng texel (255 = đủ mực), `period × period`, hàng theo y trang tăng dần.
    static let keep: [UInt8] = makeKeep()
    /// Trung bình của `keep` (0…1): độ đậm của hạt khi nhìn xa.
    static let meanKeep: CGFloat = CGFloat(keep.reduce(0) { $0 + Int($1) }) / CGFloat(keep.count * 255)

    private static func makeKeep() -> [UInt8] {
        let n = period
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> CGFloat {   // SplitMix64, hạt giống cố định
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return CGFloat(z >> 11) / CGFloat(1 << 53)
        }
        // Nhiễu tần thấp tuần hoàn (lưới 8 texel, nội suy smoothstep) cho các mảng than đậm nhạt.
        let cell = 8, m = n / cell
        let lattice = (0..<(m * m)).map { _ in next() }
        func low(_ x: Int, _ y: Int) -> CGFloat {
            let fx = CGFloat(x % cell) / CGFloat(cell), fy = CGFloat(y % cell) / CGFloat(cell)
            let x0 = x / cell, y0 = y / cell, x1 = (x0 + 1) % m, y1 = (y0 + 1) % m
            let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
            let top = lattice[y0 * m + x0] * (1 - sx) + lattice[y0 * m + x1] * sx
            let bottom = lattice[y1 * m + x0] * (1 - sx) + lattice[y1 * m + x1] * sx
            return top * (1 - sy) + bottom * sy
        }
        var out = [UInt8](repeating: 255, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let g = 0.6 * next() + 0.4 * low(x, y)
                let t = min(max((g - 0.42) / 0.4, 0), 1)
                let hole = t * t * (3 - 2 * t)               // smoothstep
                out[y * n + x] = UInt8((255 * (1 - 0.8 * hole)).rounded())
            }
        }
        return out
    }

    /// Mặt nạ xám phủ `area` (point trang), canh theo lưới texel của trang. Trả về khung trang của mặt nạ.
    static func mask(covering area: CGRect) -> (rect: CGRect, image: CGImage)? {
        func alignedDown(_ v: CGFloat) -> Int {
            Int(((v * density - CGFloat(margin)) / CGFloat(align)).rounded(.down)) * align
        }
        func alignedUp(_ v: CGFloat) -> Int {
            Int(((v * density + CGFloat(margin)) / CGFloat(align)).rounded(.up)) * align
        }
        let gx0 = alignedDown(area.minX), gy0 = alignedDown(area.minY)
        let gx1 = alignedUp(area.maxX), gy1 = alignedUp(area.maxY)
        let w = gx1 - gx0, h = gy1 - gy0
        guard w > 0, h > 0, w * h <= 16 << 20 else { return nil }
        let n = period
        var bytes = [UInt8](repeating: 0, count: w * h)
        keep.withUnsafeBufferPointer { src in
            bytes.withUnsafeMutableBufferPointer { dst in
                for r in 0..<h {
                    // Hàng 0 của ảnh nằm ở mép y lớn nhất của khung (không phụ thuộc CTM lật hay không).
                    let gy = gy1 - 1 - r
                    let row = ((gy % n) + n) % n * n
                    var i = 0
                    var gx = ((gx0 % n) + n) % n
                    while i < w {
                        let run = min(n - gx, w - i)
                        (dst.baseAddress! + r * w + i).update(from: src.baseAddress! + row + gx, count: run)
                        i += run
                        gx = 0
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let rect = CGRect(x: CGFloat(gx0) / density, y: CGFloat(gy0) / density,
                          width: CGFloat(w) / density, height: CGFloat(h) / density)
        return (rect, image)
    }
}
