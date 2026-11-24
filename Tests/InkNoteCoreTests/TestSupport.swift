import AppKit
import XCTest
@testable import InkNoteCore

/// Bộ sinh số ngẫu nhiên có seed để test lặp lại được.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension XCTestCase {
    /// Thư mục tạm, tự xoá khi test kết thúc.
    func tempDir(_ name: String = "inknote-test") -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}

enum Fixtures {
    static func points(_ xy: [(CGFloat, CGFloat)], pressure: CGFloat = 1) -> [InkPoint] {
        xy.map { InkPoint(x: $0.0, y: $0.1, pressure: pressure) }
    }

    static func stroke(_ xy: [(CGFloat, CGFloat)], kind: StrokeKind = .pen, color: RGBA = .ink,
                       width: CGFloat = 2, id: UUID = UUID()) -> Stroke {
        Stroke(id: id, kind: kind, color: color, width: width, points: points(xy))
    }

    /// Đường ngang từ (x0,y) đến (x1,y) với `n` điểm.
    static func line(from x0: CGFloat, to x1: CGFloat, y: CGFloat, n: Int = 11, color: RGBA = .ink) -> Stroke {
        let pts = (0..<n).map { i -> (CGFloat, CGFloat) in
            (x0 + (x1 - x0) * CGFloat(i) / CGFloat(n - 1), y)
        }
        return stroke(pts, color: color)
    }

    static func randomStroke(_ rng: inout SeededRNG, in size: CGSize = CGSize(width: 595, height: 842)) -> Stroke {
        let n = Int.random(in: 2...12, using: &rng)
        var x = CGFloat.random(in: 0...size.width, using: &rng)
        var y = CGFloat.random(in: 0...size.height, using: &rng)
        var pts: [InkPoint] = []
        for _ in 0..<n {
            x += CGFloat.random(in: -12...12, using: &rng)
            y += CGFloat.random(in: -12...12, using: &rng)
            pts.append(InkPoint(x: x, y: y, pressure: CGFloat.random(in: 0.5...1.5, using: &rng)))
        }
        let palette = RGBA.penPalette
        return Stroke(kind: Bool.random(using: &rng) ? .pen : .highlighter,
                      color: palette[Int.random(in: 0..<palette.count, using: &rng)],
                      width: CGFloat.random(in: 1...10, using: &rng), points: pts)
    }

    static func blankPage(_ size: CGSize = CGSize(width: 595, height: 842)) -> Page {
        Page(size: size, background: .paper(.lined))
    }

    /// Mô tả chuẩn hoá của trang: id + màu + số điểm của nét (theo thứ tự), phần tử (Equatable), thuộc tính trang.
    static func canonical(_ p: Page) -> String {
        var out = "page \(p.id) \(p.size.width)x\(p.size.height) \(p.background) \(p.paperColor)\n"
        for s in p.strokes {
            out += "S \(s.id) \(s.kind) \(s.color.r),\(s.color.g),\(s.color.b),\(s.color.a) w\(s.width) n\(s.points.count)\n"
        }
        for e in p.elements { out += "E \(e)\n" }
        return out
    }

    static func png(width: Int, height: Int, gradient: Bool = true) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for y in 0..<height {
            for x in 0..<width {
                let v = gradient ? CGFloat(x) / CGFloat(max(width - 1, 1)) : 0.5
                rep.setColor(NSColor(calibratedRed: v, green: CGFloat(y) / CGFloat(max(height - 1, 1)), blue: 0.3, alpha: 1),
                             atX: x, y: y)
            }
        }
        return rep.representation(using: .png, properties: [:])!
    }

    static func pdf(pages: Int, size: CGSize = CGSize(width: 300, height: 400)) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let ctx = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        for i in 0..<pages {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(CGColor(gray: 0.9, alpha: 1))
            ctx.fill(CGRect(x: 20, y: 20 + CGFloat(i) * 10, width: 100, height: 60))
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }
}
