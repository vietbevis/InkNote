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

    func testColoredSampleUsesColor() throws {
        let img = try XCTUnwrap(PenStyleSample.image(for: .ballpoint, color: RGBA(1, 0, 0, 1), width: 3, scale: 2))
        let b = bytes(img)
        let hit = stride(from: 0, to: b.count, by: 4).contains { b[$0 + 3] == 255 && b[$0] > 200 && b[$0 + 2] < 60 }
        XCTAssertTrue(hit)
    }

    func testRenderingIsDeterministic() throws {
        for s in PenStyle.allCases {
            XCTAssertEqual(bytes(try XCTUnwrap(PenStyleSample.image(for: s, scale: 2))),
                           bytes(try XCTUnwrap(PenStyleSample.image(for: s, scale: 2))), "\(s)")
        }
    }

    func testFountainSampleShowsThickAndThinParts() {
        let g = StrokeGeometry.geometry(for: PenStyleSample.stroke(for: .fountain))
        let widths = g.buckets.map { $0.width }
        XCTAssertGreaterThanOrEqual(widths.max()!, 2 * widths.min()!)
    }

    private func inked(_ img: CGImage) -> Int {
        let b = bytes(img)
        return stride(from: 3, to: b.count, by: 4).filter { b[$0] > 0 }.count
    }

    func testSampleImageReflectsWidth() throws {
        let thin = inked(try XCTUnwrap(PenStyleSample.image(for: .ballpoint, color: RGBA(0, 0, 0, 1), width: 1, scale: 2)))
        let thick = inked(try XCTUnwrap(PenStyleSample.image(for: .ballpoint, color: RGBA(0, 0, 0, 1), width: 6, scale: 2)))
        let thinAgain = inked(try XCTUnwrap(PenStyleSample.image(for: .ballpoint, color: RGBA(0, 0, 0, 1), width: 1, scale: 2)))
        XCTAssertGreaterThan(thick, thin)
        XCTAssertEqual(thinAgain, thin)
    }

    func testPreviewFitsMaxWidth() throws {
        for slot in [WidthSlot.pen(.ballpoint), .pen(.pencil), .highlighter] {
            let maxW = slot.range.upperBound
            let img = try XCTUnwrap(PenStyleSample.preview(for: .ballpoint, color: RGBA(0, 0, 0, 1),
                                                           width: maxW, slot: slot, scale: 2))
            let b = bytes(img)
            func rowInked(_ y: Int) -> Bool { (0..<img.width).contains { b[(y * img.width + $0) * 4 + 3] > 0 } }
            XCTAssertFalse(rowInked(0), "\(slot) top")
            XCTAssertFalse(rowInked(img.height - 1), "\(slot) bottom")
            func colInked(_ x: Int) -> Bool { (0..<img.height).contains { b[($0 * img.width + x) * 4 + 3] > 0 } }
            XCTAssertFalse(colInked(0), "\(slot) left")
            XCTAssertFalse(colInked(img.width - 1), "\(slot) right")
            XCTAssertTrue((0..<img.height).contains(where: rowInked))
            XCTAssertEqual(CGFloat(img.height), PenStyleSample.previewSize(for: slot).height * 2)
        }
    }

    func testDotDiameterMonotonicAndBounded() {
        var prev: CGFloat = 0
        var w: CGFloat = 0.5
        for i in 0...395 {
            w = 0.5 + CGFloat(i) * 0.1
            let d = WidthSlot.dotDiameter(forWidth: w)
            XCTAssertGreaterThan(d, prev, "w=\(w)")
            XCTAssertGreaterThanOrEqual(d, 3)
            XCTAssertLessThanOrEqual(d, 18)
            prev = d
        }
    }
}
