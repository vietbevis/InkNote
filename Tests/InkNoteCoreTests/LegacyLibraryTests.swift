import XCTest
@testable import InkNoteCore

/// Review Focus 1: thư viện do bản app gốc ghi (nét `"pts"` là mảng Float phẳng, không có `kind`/camera)
/// phải mở, sửa, lưu và mở lại với các nét y hệt. JSON dưới đây viết tay, KHÔNG dùng encoder mới.
@MainActor
final class LegacyLibraryTests: XCTestCase {
    private let nbID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let pageID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    private let s1 = UUID(uuidString: "01010101-0101-0101-0101-010101010101")!
    private let s2 = UUID(uuidString: "02020202-0202-0202-0202-020202020202")!

    private let pts1: [Float] = [10.5, 20.25, 1.0, 30.75, 40.125, 0.8, 55.5, 60, 0.6]
    private let pts2: [Float] = [100, 100, 1, 120.5, 130.5, 1]

    private func writeOriginalFormat(into root: URL) throws {
        let dir = root.appendingPathComponent(nbID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func stroke(_ id: UUID, kind: String, pts: [Float], width: Double) -> String {
            """
            {"id":"\(id.uuidString)","kind":"\(kind)","color":{"r":0.11,"g":0.11,"b":0.13,"a":1},"width":\(width),\
            "pts":[\(pts.map { "\($0)" }.joined(separator: ","))]}
            """
        }
        let notebook = """
        {"id":"\(nbID.uuidString)","title":"Sổ cũ","created":780000000,"modified":780000100,\
        "pages":[{"id":"\(pageID.uuidString)","size":[595,842],"background":{"paper":{"_0":"lined"}},\
        "paperColor":{"r":1,"g":1,"b":1,"a":1},\
        "strokes":[\(stroke(s1, kind: "pen", pts: pts1, width: 2)),\(stroke(s2, kind: "highlighter", pts: pts2, width: 12))],\
        "elements":[]}]}
        """
        let meta = """
        {"id":"\(nbID.uuidString)","title":"Sổ cũ","modified":780000100,"pageCount":1}
        """
        try Data(notebook.utf8).write(to: dir.appendingPathComponent("notebook.json"))
        try Data(meta.utf8).write(to: dir.appendingPathComponent("meta.json"))
    }

    private func assertPoints(_ s: Stroke, equal flat: [Float], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(s.points.count, flat.count / 3, file: file, line: line)
        for (i, p) in s.points.enumerated() {
            XCTAssertEqual(p.x, CGFloat(flat[i * 3]), accuracy: 1e-4, file: file, line: line)
            XCTAssertEqual(p.y, CGFloat(flat[i * 3 + 1]), accuracy: 1e-4, file: file, line: line)
            XCTAssertEqual(p.pressure, CGFloat(flat[i * 3 + 2]), accuracy: 1e-4, file: file, line: line)
        }
    }

    func testOriginalFormatNotebookRoundTrips() throws {
        let root = tempDir("legacy-lib")
        try writeOriginalFormat(into: root)

        let lib = LibraryStore(root: root, moveToTrash: false)
        XCTAssertEqual(lib.notebooks.map(\.id), [nbID], "thư viện cũ phải được liệt kê")
        XCTAssertEqual(lib.notebooks.first?.kind, .notebook)
        XCTAssertEqual(lib.notebooks.first?.pageCount, 1)

        let ed = try NotebookEditor(id: nbID, library: lib)
        XCTAssertEqual(ed.notebook.kind, .notebook)
        XCTAssertNil(ed.boardCamera)
        let page = try XCTUnwrap(ed.notebook.pages.first)
        XCTAssertEqual(page.strokes.count, 2)
        assertPoints(page.strokes[0], equal: pts1)
        assertPoints(page.strokes[1], equal: pts2)
        XCTAssertEqual(page.strokes[1].kind, .highlighter)

        let added = Fixtures.line(from: 200, to: 300, y: 400)
        ed.addStroke(added, to: page.id)
        ed.saveNow(sync: true)
        ed.close()

        let lib2 = LibraryStore(root: root, moveToTrash: false)
        let ed2 = try NotebookEditor(id: nbID, library: lib2)
        let strokes = try XCTUnwrap(ed2.notebook.pages.first).strokes
        XCTAssertEqual(strokes.count, 3)
        XCTAssertEqual(strokes.map(\.id), [s1, s2, added.id])
        assertPoints(strokes[0], equal: pts1)
        assertPoints(strokes[1], equal: pts2)
        XCTAssertEqual(strokes[2].points.count, added.points.count)
        XCTAssertEqual(ed2.notebook.title, "Sổ cũ")
        XCTAssertEqual(ed2.notebook.kind, .notebook)
    }
}
