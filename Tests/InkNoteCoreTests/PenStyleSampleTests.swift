import CoreGraphics
import XCTest
@testable import InkNoteCore

final class PenStyleSampleTests: XCTestCase {
    private func bytes(_ img: CGImage) -> [UInt8] {
        let w = img.width, h = img.height
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
    }

    func testSamplesAreNonEmptyAndDistinct() throws {
        let all = try PenStyle.allCases.map { s in bytes(try XCTUnwrap(PenStyleSample.image(for: s, scale: 2))) }
        for b in all { XCTAssertTrue(stride(from: 3, to: b.count, by: 4).contains { b[$0] > 0 }) }
        for i in 0..<all.count { for j in (i + 1)..<all.count { XCTAssertNotEqual(all[i], all[j], "\(i) vs \(j)") } }
    }

    func testDashedSampleHasGapsAlongCentreLine() throws {
        let img = try XCTUnwrap(PenStyleSample.image(for: .dashed, scale: 4))
        let b = bytes(img)
        // Cột ở giữa đường cong có thể lệch khỏi trục; quét mọi cột và đếm cột hoàn toàn trong suốt giữa hai đầu nét.
        var empty = 0, filled = 0
        for x in (4 * 6)..<(img.width - 4 * 6) {
            let col = (0..<img.height).contains { b[($0 * img.width + x) * 4 + 3] > 0 }
            if col { filled += 1 } else { empty += 1 }
        }
        XCTAssertGreaterThan(empty, 0)
        XCTAssertGreaterThan(filled, 0)
        let solid = bytes(try XCTUnwrap(PenStyleSample.image(for: .ballpoint, scale: 4)))
        var solidEmpty = 0
        for x in (4 * 6)..<(img.width - 4 * 6) where !(0..<img.height).contains(where: { solid[($0 * img.width + x) * 4 + 3] > 0 }) { solidEmpty += 1 }
        XCTAssertEqual(solidEmpty, 0)
    }

    func testRenderingIsDeterministic() throws {
        for s in PenStyle.allCases {
            XCTAssertEqual(bytes(try XCTUnwrap(PenStyleSample.image(for: s, scale: 2))),
                           bytes(try XCTUnwrap(PenStyleSample.image(for: s, scale: 2))), "\(s)")
        }
    }

    func testPresetSampleCarriesPresetColour() throws {
        let img = try XCTUnwrap(PenStyleSample.presetImage(style: .ballpoint, color: RGBA(0.9, 0.1, 0.1, 1), width: 3, scale: 2))
        let b = bytes(img)
        var red = 0
        for i in stride(from: 0, to: b.count, by: 4) where b[i + 3] == 255 && b[i] > 200 && b[i + 1] < 60 && b[i + 2] < 60 { red += 1 }
        XCTAssertGreaterThan(red, 50)
        // Thẻ giấy: góc giữa ảnh gần trắng, không trong suốt.
        XCTAssertEqual(b[(img.width * 3 + img.width / 2) * 4 + 3], 255)
    }

    func testFountainSampleShowsThickAndThinParts() {
        let g = StrokeGeometry.geometry(for: PenStyleSample.stroke(for: .fountain))
        let widths = g.buckets.map { $0.width }
        XCTAssertGreaterThanOrEqual(widths.max()!, 2 * widths.min()!)
    }
}
