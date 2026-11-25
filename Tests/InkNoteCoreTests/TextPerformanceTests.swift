import AppKit
import XCTest
@testable import InkNoteCore

/// Bộ nhớ đệm bố cục chữ (tile bảng trắng / vẽ lặp không dựng lại framesetter) và gom cập nhật thanh tuỳ chọn khi gõ.
final class TextLayoutCacheTests: XCTestCase {
    private func box(_ s: String = "Câu 1. Tính giá trị của biểu thức 2x + 3 khi x = 2 👍") -> TextContent {
        TextContent(string: s, fontSize: 16, color: .ink).applying(.highlight(RGBA(1, 1, 0)), to: NSRange(location: 0, length: 6))
    }

    private func ctx() -> CGContext {
        CGContext(data: nil, width: 300, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    func testRepeatedDrawsAndMeasuresBuildOneFramesetter() {
        let cache = TextLayoutCache(countLimit: 64)
        let tc = box()
        let frame = CGRect(x: 10, y: 10, width: 260, height: 90)
        for _ in 0..<5 {
            TextMetrics.draw(tc, in: frame, ctx(), cache: cache)
            _ = TextMetrics.contentHeight(tc, width: 260, cache: cache)
        }
        XCTAssertEqual(cache.framesetterBuilds, 1)
        // Bề rộng khác hoặc nội dung khác → bố cục mới.
        _ = TextMetrics.contentHeight(tc, width: 200, cache: cache)
        XCTAssertEqual(cache.framesetterBuilds, 2)
        _ = TextMetrics.contentHeight(tc.applying(.bold, to: nil), width: 200, cache: cache)
        XCTAssertEqual(cache.framesetterBuilds, 3)
        // Vị trí khung không ảnh hưởng bố cục (kéo di chuyển hộp không đo lại).
        TextMetrics.draw(tc, in: frame.offsetBy(dx: 40, dy: 70), ctx(), cache: cache)
        XCTAssertEqual(cache.framesetterBuilds, 3)
    }

    func testCachedDrawingIsPixelIdenticalToUncached() {
        let tc = box()
        let frame = CGRect(x: 10, y: 10, width: 260, height: 90)
        func render(_ c: TextLayoutCache) -> Data {
            let g = ctx()
            TextMetrics.draw(tc, in: frame, g, cache: c)
            return Data(bytes: g.data!, count: g.bytesPerRow * 120)
        }
        let cache = TextLayoutCache(countLimit: 8)
        let first = render(cache), second = render(cache)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first, render(TextLayoutCache(countLimit: 8)))
        XCTAssertEqual(cache.framesetterBuilds, 1)
    }

    func testConcurrentDrawingSharesOneLayout() {
        let cache = TextLayoutCache(countLimit: 64)
        let tc = box()
        let results = LockedBox<Set<Data>>([])
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            for _ in 0..<40 {
                let g = ctx()
                TextMetrics.draw(tc, in: CGRect(x: 10, y: 10, width: 260, height: 90), g, cache: cache)
                _ = TextMetrics.contentHeight(tc, width: 260, cache: cache)
                let d = Data(bytes: g.data!, count: g.bytesPerRow * 120)
                results.mutate { $0.insert(d) }
            }
        }
        XCTAssertEqual(results.value.count, 1, "mọi luồng ra cùng ảnh")
        XCTAssertLessThanOrEqual(cache.framesetterBuilds, 4, "tối đa mỗi luồng dựng một lần khi cùng trượt cache")
    }

    /// Kéo đổi cỡ một hộp (mỗi bước chuột một bề rộng) không được đẩy bố cục của các hộp khác ra khỏi cache.
    func testResizeDragDoesNotEvictOtherBoxes() {
        let cache = TextLayoutCache(countLimit: 4)
        let others = ["Hộp B", "Hộp C", "Hộp D"].map { box($0) }
        for o in others { _ = TextMetrics.contentHeight(o, width: 200, cache: cache) }
        let dragged = box()
        for w in stride(from: CGFloat(120), through: 320, by: 1) {
            _ = TextMetrics.contentHeight(dragged, width: w, cache: cache)
            TextMetrics.draw(dragged, in: CGRect(x: 0, y: 0, width: w, height: 90), ctx(), cache: cache)
        }
        let before = cache.framesetterBuilds
        for o in others { _ = TextMetrics.contentHeight(o, width: 200, cache: cache) }
        XCTAssertEqual(cache.framesetterBuilds, before, "bố cục các hộp khác vẫn còn trong cache")
        // Bề rộng vừa thả tay vẫn còn (vẽ lại tile sau khi kéo không dựng lại).
        _ = TextMetrics.contentHeight(dragged, width: 320, cache: cache)
        XCTAssertEqual(cache.framesetterBuilds, before)
    }

    /// Một CTFrame trong cache được vẽ từ nhiều luồng tile; Core Text không cam kết CTFrameDraw an toàn đồng thời
    /// trên cùng một frame → mỗi lần vẽ một bố cục chung phải tuần tự.
    func testSharedLayoutIsNeverDrawnConcurrently() {
        let cache = TextLayoutCache(countLimit: 64)
        let tc = box(String(repeating: "Câu 1. Tính giá trị của biểu thức 2x + 3 khi x = 2 👍 ", count: 6))
        let frame = CGRect(x: 10, y: 10, width: 260, height: 400)
        let layout = TextMetrics.layout(tc, width: frame.width, cache: cache)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for _ in 0..<30 { TextMetrics.draw(tc, in: frame, ctx(), cache: cache) }
        }
        XCTAssertEqual(layout.peakConcurrentDraws, 1)
    }
}

@MainActor
final class EditingStyleSyncTests: XCTestCase {
    final class FakeClock {
        var now: TimeInterval = 0
        var scheduled: [(TimeInterval, () -> Void)] = []
        func run(until t: TimeInterval) {
            now = t
            while let i = scheduled.firstIndex(where: { $0.0 <= t }) { let b = scheduled.remove(at: i).1; b() }
        }
    }

    func testSelectionChangeAloneUpdatesImmediately() {
        let clock = FakeClock()
        var pushes = 0
        let sync = EditingStyleSync(delay: 0.15, clock: { clock.now }, schedule: { d, b in clock.scheduled.append((clock.now + d, b)) }) { pushes += 1 }
        sync.selectionChanged()
        XCTAssertEqual(pushes, 1)
        clock.run(until: 5)
        sync.selectionChanged()
        XCTAssertEqual(pushes, 2)
    }

    func testTypingIsDebounced() {
        let clock = FakeClock()
        var pushes = 0
        let sync = EditingStyleSync(delay: 0.15, clock: { clock.now }, schedule: { d, b in clock.scheduled.append((clock.now + d, b)) }) { pushes += 1 }
        // 30 phím, mỗi phím: đổi vùng chọn (con trỏ dời) rồi đổi chữ, cách nhau 50 ms.
        for i in 0..<30 {
            clock.run(until: Double(i) * 0.05)
            sync.selectionChanged()
            sync.textChanged()
        }
        XCTAssertLessThanOrEqual(pushes, 1, "chỉ phím đầu (đổi vùng chọn trước khi gõ) được tính ngay")
        clock.run(until: 10)
        XCTAssertEqual(pushes, 2, "gõ xong: tính lại đúng một lần")
        // Áp kiểu từ thanh tuỳ chọn: đẩy ngay.
        sync.flush()
        XCTAssertEqual(pushes, 3)
    }
}

/// Khi gõ: khung hộp đo bằng layout manager của text view (không chuyển attributed string → TextContent, không CoreText).
@MainActor
final class TypingFrameTests: XCTestCase {
    func testTypingFrameGrowsWithTextAndMatchesCommittedFit() {
        let tc = TextContent(string: "Một", fontSize: 18, color: .ink)
        let tv = RichTextView(frame: .zero)
        RichTextEditing.configure(tv, content: tc, zoom: 1, paper: .white)
        let start = CGRect(x: 30, y: 40, width: 180, height: TextMetrics.contentHeight(tc, width: 180))
        RichTextEditing.layout(tv, textFrame: start, scale: 1, pointSize: 1)
        XCTAssertEqual(RichTextEditing.typingFrame(tv, current: start, scale: 1), start, "một dòng: không đổi")

        tv.insertText(" hai ba bốn năm sáu bảy tám chín mười mười một mười hai", replacementRange: NSRange(location: 3, length: 0))
        let grown = RichTextEditing.typingFrame(tv, current: start, scale: 1)
        XCTAssertEqual(grown.origin, start.origin)
        XCTAssertEqual(grown.width, start.width)
        XCTAssertGreaterThan(grown.height, start.height * 2)
        let committed = RichTextEditing.content(of: tv, box: tc, zoom: 1).fittedFrame(start)
        XCTAssertEqual(grown.height, committed.height, accuracy: 2, "khung khi gõ khớp khung lúc chốt (không nhảy)")

        // Xoá bớt chữ: không co lại khi đang soạn (giống fittedFrame).
        tv.selectAll(nil); tv.insertText("x", replacementRange: tv.selectedRange())
        XCTAssertEqual(RichTextEditing.typingFrame(tv, current: grown, scale: 1), grown)
    }
}
