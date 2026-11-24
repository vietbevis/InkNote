import AppKit
import XCTest
@testable import InkNoteCore

final class ElementRenderingTests: XCTestCase {
    private func bitmap(_ w: Int, _ h: Int) -> CGContext {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)     // gốc trên-trái như PageRenderer
        return ctx
    }

    /// Hàng (từ trên xuống) thấp nhất có pixel không trong suốt.
    private func lowestInkRow(_ ctx: CGContext) -> Int {
        let w = ctx.width, h = ctx.height
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return -1 }
        let bpr = ctx.bytesPerRow
        var low = -1
        for row in 0..<h {   // bộ nhớ: hàng 0 = đỉnh ảnh
            for x in 0..<w where data[row * bpr + x * 4 + 3] > 40 { low = row; break }
        }
        return low
    }

    private let viet = TextContent(
        string: "Xin chào, đây là một đoạn văn bản tiếng Việt khá dài để kiểm tra việc ngắt dòng và đo chiều cao.\nDòng thứ hai: Nguyễn Văn Việt — ươ ế ộ ữ.",
        fontSize: 16, color: .ink)

    // MARK: ảnh

    func testOverlayImageMissDoesNotDecodeAndReportsMiss() throws {
        let assets = AssetStore(notebookFolder: tempDir("nb"))
        let name = try assets.add(data: Fixtures.png(width: 300, height: 200), ext: "png")
        let page = Page(size: Page.whiteboardNominalSize, background: .paper(.blank), strokes: [],
                        elements: [PageElement(frame: CGRect(x: 10, y: 10, width: 100, height: 60), content: .image(asset: name))])
        let misses = MissBox()
        var o = RenderOptions()
        o.allowSynchronousImages = false
        o.onImageMiss = { n, _ in misses.add(n) }
        PageRenderer.drawPage(page, in: bitmap(200, 100), assets: assets, options: o)
        XCTAssertEqual(misses.names, [name])
        XCTAssertNil(assets.cachedImage(name, maxPixel: 128), "không được giải mã đồng bộ")
        _ = assets.image(name, maxPixel: 128)   // cache đã ấm
        PageRenderer.drawPage(page, in: bitmap(200, 100), assets: assets, options: o)
        XCTAssertEqual(misses.names.count, 1, "cache có rồi thì không báo miss nữa")
    }

    func testAssetStoreDedupesAsyncDecodeRequests() throws {
        let assets = AssetStore(notebookFolder: tempDir("nb"))
        let name = try assets.add(data: Fixtures.png(width: 300, height: 200), ext: "png")
        let exp = expectation(description: "decoded")
        exp.expectedFulfillmentCount = 1
        exp.assertForOverFulfill = true
        let started = [assets.requestDecode(name, maxPixel: 128) { exp.fulfill() },
                       assets.requestDecode(name, maxPixel: 128) { exp.fulfill() }]
        XCTAssertEqual(started, [true, false])
        wait(for: [exp], timeout: 5)
        XCTAssertNotNil(assets.cachedImage(name, maxPixel: 128))
    }

    // MARK: chữ (CoreText)

    func testTextHeightMatchesCoreTextFrameForVietnamese() throws {
        let width: CGFloat = 220
        let lines = TextMetrics.lineCount(viet, width: width)
        XCTAssertGreaterThanOrEqual(lines, 4, "đoạn dài phải xuống nhiều dòng")
        let h = TextMetrics.height(viet, width: width)
        let line = TextMetrics.font(viet).ascender - TextMetrics.font(viet).descender + TextMetrics.font(viet).leading
        XCTAssertEqual(h, ceil(line * CGFloat(lines)) + 4, accuracy: CGFloat(lines) + 1)
        // Khung đo bằng CoreText khớp với chữ vẽ thật: dòng cuối nằm trong khung, và chạm gần đáy.
        let ctx = bitmap(Int(width), Int(h) + 40)
        let el = PageElement(frame: CGRect(x: 0, y: 0, width: width, height: h), content: .text(viet))
        PageRenderer.drawElement(el, frame: el.frame, in: ctx, assets: nil, clip: nil)
        let low = CGFloat(lowestInkRow(ctx))
        XCTAssertLessThanOrEqual(low, h, "chữ vẽ vượt khung đo")
        XCTAssertGreaterThan(low, h - line - 4, "khung đo cao hơn chữ vẽ quá nhiều")
    }

    func testRenderingTextFromFourThreadsConcurrently() {
        let width: CGFloat = 220
        let h = TextMetrics.height(viet, width: width)
        let results = LockedBox<[Int]>([])
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            for _ in 0..<25 {
                let ctx = bitmap(Int(width), Int(h) + 10)
                let el = PageElement(frame: CGRect(x: 0, y: 0, width: width, height: h), content: .text(viet))
                PageRenderer.drawElement(el, frame: el.frame, in: ctx, assets: nil, clip: nil)
                results.mutate { $0.append(lowestInkRow(ctx)) }
            }
        }
        let all = results.value
        XCTAssertEqual(all.count, 100)
        XCTAssertEqual(Set(all).count, 1, "mọi luồng phải ra cùng kết quả")
        XCTAssertGreaterThan(all[0], 0)
    }
}

final class MissBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _names: [String] = []
    func add(_ n: String) { lock.lock(); _names.append(n); lock.unlock() }
    var names: [String] { lock.lock(); defer { lock.unlock() }; return _names }
}

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    func mutate(_ f: (inout T) -> Void) { lock.lock(); f(&v); lock.unlock() }
    var value: T { lock.lock(); defer { lock.unlock() }; return v }
}
