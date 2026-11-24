import AppKit
import XCTest
@testable import InkNoteCore

final class NotebookIOTests: XCTestCase {
    private func sampleNotebook(kind: NotebookKind = .notebook) -> Notebook {
        var rng = SeededRNG(seed: 5)
        var p1 = Page(size: CGSize(width: 595, height: 842), background: .paper(.grid), paperColor: .cream)
        for _ in 0..<5 { p1.strokes.append(Fixtures.randomStroke(&rng)) }
        p1.elements = [
            PageElement(frame: CGRect(x: 10, y: 20, width: 100, height: 30),
                        content: .text(TextContent(string: "xin chào", fontSize: 18, color: .ink, bold: true))),
            PageElement(frame: CGRect(x: 50, y: 60, width: 80, height: 80), content: .image(asset: "a.png")),
        ]
        let p2 = Page(size: CGSize(width: 300, height: 400), background: .pdf(asset: "b.pdf", index: 2))
        let p3 = Page(size: CGSize(width: 300, height: 400), background: .image(asset: "c.jpg"))
        return Notebook(id: UUID(), title: "Thử nghiệm", created: Date(timeIntervalSince1970: 1_700_000_000),
                        modified: Date(timeIntervalSince1970: 1_700_000_100), pages: [p1, p2, p3], kind: kind)
    }

    func testRoundtripInTempDir() throws {
        let dir = tempDir()
        let nb = sampleNotebook()
        try NotebookIO.write(nb, to: dir, thumbnail: Data([1, 2, 3]))
        let back = try NotebookIO.read(from: dir)
        XCTAssertEqual(back.id, nb.id)
        XCTAssertEqual(back.title, nb.title)
        XCTAssertEqual(back.created, nb.created)
        XCTAssertEqual(back.kind, .notebook)
        XCTAssertEqual(back.pages.count, 3)
        for (a, b) in zip(back.pages, nb.pages) {
            XCTAssertEqual(Fixtures.canonical(a), Fixtures.canonical(b))
        }
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("thumb.png")), Data([1, 2, 3]))
    }

    func testMeta() throws {
        let dir = tempDir()
        let nb = sampleNotebook(kind: .whiteboard)
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let meta = try NotebookIO.readMeta(from: dir)
        XCTAssertEqual(meta.id, nb.id)
        XCTAssertEqual(meta.title, nb.title)
        XCTAssertEqual(meta.pageCount, 3)
        XCTAssertEqual(meta.kind, .whiteboard)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("thumb.png").path))
    }

    func testLegacyFileWithoutKindAndWithPtsStillLoads() throws {
        let dir = tempDir()
        let nb = sampleNotebook(kind: .whiteboard)
        try NotebookIO.write(nb, to: dir, thumbnail: nil)

        // Dựng file cũ: chỉ bỏ "kind" ở cấp sổ/meta, và đổi định dạng điểm.
        func legacy(_ file: String) throws {
            let url = dir.appendingPathComponent(file)
            var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            obj["kind"] = nil
            if var pages = obj["pages"] as? [[String: Any]] {
                for pi in pages.indices {
                    guard var strokes = pages[pi]["strokes"] as? [[String: Any]] else { continue }
                    for si in strokes.indices {
                        if let b64 = strokes[si]["p"] as? String, let bytes = Data(base64Encoded: b64) {
                            strokes[si]["p"] = nil
                            strokes[si]["pts"] = Stroke.decodePacked(bytes).flatMap { [Double($0.x), Double($0.y), Double($0.pressure)] }
                        }
                    }
                    pages[pi]["strokes"] = strokes
                }
                obj["pages"] = pages
            }
            try JSONSerialization.data(withJSONObject: obj).write(to: url)
        }
        try legacy("notebook.json")
        try legacy("meta.json")

        let raw = try String(contentsOf: dir.appendingPathComponent("notebook.json"), encoding: .utf8)
        XCTAssertTrue(raw.contains("\"pts\""))
        XCTAssertFalse(raw.contains("\"p\":\""))

        let back = try NotebookIO.read(from: dir)
        XCTAssertEqual(back.kind, .notebook, "thiếu kind → mặc định notebook")
        XCTAssertFalse(back.isWhiteboard)
        XCTAssertEqual(back.pages[0].strokes.count, nb.pages[0].strokes.count)
        for (a, b) in zip(back.pages[0].strokes, nb.pages[0].strokes) {
            XCTAssertEqual(a.id, b.id)
            XCTAssertEqual(a.points.count, b.points.count)
        }
        XCTAssertEqual(try NotebookIO.readMeta(from: dir).kind, .notebook)
    }

    func testWhiteboardKindRoundtrip() throws {
        let dir = tempDir()
        let nb = sampleNotebook(kind: .whiteboard)
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let back = try NotebookIO.read(from: dir)
        XCTAssertEqual(back.kind, .whiteboard)
        XCTAssertTrue(back.isWhiteboard)
    }

    func testReadMissingFileThrows() {
        XCTAssertThrowsError(try NotebookIO.read(from: tempDir()))
        XCTAssertThrowsError(try NotebookIO.readMeta(from: tempDir()))
    }
}

final class WhiteboardThumbnailTests: XCTestCase {
    func testTallNarrowContentThumbnailIsBounded() throws {
        var page = Page(size: Page.whiteboardNominalSize, background: .paper(.dotted))
        page.strokes = [Fixtures.stroke([(0, 0), (10, 100_000)])]
        let nb = Notebook(id: UUID(), title: "w", created: Date(), modified: Date(), pages: [page], kind: .whiteboard)
        let data = try XCTUnwrap(PageRenderer.thumbnailPNG(for: nb, assets: nil, width: 320))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertLessThanOrEqual(rep.pixelsHigh, 330)
        XCTAssertLessThanOrEqual(rep.pixelsWide, 330)
    }
}
