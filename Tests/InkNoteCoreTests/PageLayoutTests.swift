import XCTest
@testable import InkNoteCore

final class PageLayoutTests: XCTestCase {
    private func mixedSizes(_ n: Int, seed: UInt64 = 3) -> [CGSize] {
        var rng = SeededRNG(seed: seed)
        return (0..<n).map { _ in CGSize(width: CGFloat.random(in: 300...900, using: &rng), height: CGFloat.random(in: 400...1200, using: &rng)) }
    }

    func testIndicesIntersectingReturnsOnlyVisiblePages() {
        let l = PageLayout(sizes: Array(repeating: CGSize(width: 595, height: 842), count: 500))
        XCTAssertEqual(l.indices(intersecting: CGRect(x: 0, y: 40, width: 800, height: 900)), 0..<2)
        XCTAssertTrue(l.indices(intersecting: CGRect(x: 0, y: -500, width: 800, height: 100)).isEmpty)
        XCTAssertTrue(l.indices(intersecting: CGRect(x: 0, y: l.documentSize.height + 10, width: 800, height: 100)).isEmpty)
    }

    func testFramesAreStackedAndCentred() {
        let l = PageLayout(sizes: [CGSize(width: 600, height: 800), CGSize(width: 400, height: 500)], margin: 40, gap: 24)
        XCTAssertEqual(l.documentSize.width, 680)
        XCTAssertEqual(l.frames[0], CGRect(x: 40, y: 40, width: 600, height: 800))
        XCTAssertEqual(l.frames[1].minY, 40 + 800 + 24)
        XCTAssertEqual(l.frames[1].midX, 340, accuracy: 1)
        XCTAssertEqual(l.documentSize.height, 40 + 800 + 24 + 500 + 40)
    }

    func testPageIndexAtYBinarySearchMatchesLinearScan() {
        let l = PageLayout(sizes: mixedSizes(500))
        var rng = SeededRNG(seed: 11)
        for _ in 0..<1_000 {
            let y = CGFloat.random(in: -100...(l.documentSize.height + 100), using: &rng)
            var want = 0
            for (i, f) in l.frames.enumerated() { if f.minY - l.gap <= y { want = i } else { break } }
            XCTAssertEqual(l.pageIndex(atY: y), want, "y=\(y)")
        }
    }

    func testIndicesMatchLinearScan() {
        let l = PageLayout(sizes: mixedSizes(300))
        var rng = SeededRNG(seed: 5)
        for _ in 0..<300 {
            let y = CGFloat.random(in: 0...l.documentSize.height, using: &rng)
            let r = CGRect(x: 0, y: y, width: 900, height: CGFloat.random(in: 1...2000, using: &rng))
            let want = l.frames.indices.filter { l.frames[$0].maxY > r.minY && l.frames[$0].minY < r.maxY }
            let got = l.indices(intersecting: r)
            XCTAssertEqual(Array(got), want)
        }
    }

    func testLayoutOf500PagesIsFast() {
        let sizes = mixedSizes(500)
        measure { _ = PageLayout(sizes: sizes) }
        let start = CFAbsoluteTimeGetCurrent()
        _ = PageLayout(sizes: sizes)
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 0.005)
    }

    func testViewsToKeepAlwaysIncludesBusyPages() {
        let l = PageLayout(sizes: Array(repeating: CGSize(width: 595, height: 842), count: 50))
        let keep = l.viewsToKeep(visible: 10..<13, busy: [40, 2])
        XCTAssertEqual(keep, [10, 11, 12, 40, 2])
        XCTAssertEqual(l.viewsToKeep(visible: 3..<3, busy: []), [])
        XCTAssertEqual(l.viewsToKeep(visible: 3..<5, busy: [99]), [3, 4], "chỉ số ngoài phạm vi bị bỏ")
    }
}
