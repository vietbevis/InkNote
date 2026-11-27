import AppKit
import XCTest
@testable import InkNoteCore

@MainActor
final class PenStyleModelTests: XCTestCase {
    private func styled(_ style: PenStyle) -> Stroke {
        Stroke(kind: .pen, color: .ink, width: 3,
               points: Fixtures.points([(0, 0), (10, 0), (20, 0), (30, 0), (40, 0), (50, 0)]), style: style)
    }

    private func json(_ s: Stroke) throws -> String {
        String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
    }

    func testCodingOmitsBallpointKey() throws {
        XCTAssertFalse(try json(styled(.ballpoint)).contains("\"st\""))
        XCTAssertTrue(try json(styled(.dashed)).contains("\"st\""))
    }

    func testTitlesAreExact() {
        XCTAssertEqual(PenStyle.allCases.map(\.title), ["Bút bi", "Bút chì", "Bút máy", "Nét đứt"])
    }

    func testBallpointJSONIsByteIdenticalToLegacyKeySet() throws {
        let id = UUID()
        let s = Stroke(id: id, kind: .pen, color: .ink, width: 2, points: Fixtures.points([(1, 2), (3, 4)]))
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        let got = String(decoding: try enc.encode(s), as: UTF8.self)
        let c = String(decoding: try enc.encode(RGBA.ink), as: UTF8.self)
        let p = Stroke.encodePacked(Fixtures.points([(1, 2), (3, 4)])).base64EncodedString().replacingOccurrences(of: "/", with: "\\/")
        XCTAssertEqual(got, "{\"color\":\(c),\"id\":\"\(id.uuidString)\",\"kind\":\"pen\",\"p\":\"\(p)\",\"width\":2}")
    }

    func testCodingRoundTripsStyles() throws {
        for st in PenStyle.allCases {
            let s = styled(st)
            let back = try JSONDecoder().decode(Stroke.self, from: JSONEncoder().encode(s))
            XCTAssertEqual(back.style, st)
            XCTAssertEqual(back, s)
        }
    }

    func testOldJSONDecodesBallpoint() throws {
        let id = UUID().uuidString
        let color = String(decoding: try JSONEncoder().encode(RGBA.ink), as: UTF8.self)
        let legacy = "{\"id\":\"\(id)\",\"kind\":\"pen\",\"color\":\(color),\"width\":2,\"pts\":[1,2,1,3,4,1]}"
        XCTAssertEqual(try JSONDecoder().decode(Stroke.self, from: Data(legacy.utf8)).style, .ballpoint)
        let packed = Stroke.encodePacked(Fixtures.points([(1, 2), (3, 4)])).base64EncodedString()
        let modern = "{\"id\":\"\(id)\",\"kind\":\"pen\",\"color\":\(color),\"width\":2,\"p\":\"\(packed)\"}"
        XCTAssertEqual(try JSONDecoder().decode(Stroke.self, from: Data(modern.utf8)).style, .ballpoint)
    }

    func testTranslateScaleKeepStyle() {
        let s = styled(.fountain)
        XCTAssertEqual(s.translated(by: CGSize(width: 5, height: 5)).style, .fountain)
        XCTAssertEqual(s.scaled(by: 2, about: .zero).style, .fountain)
    }

    func testPartialEraseKeepsStyle() throws {
        let s = styled(.dashed)
        let pieces = try XCTUnwrap(StrokeOps.erase(s, samples: [CGPoint(x: 25, y: 0)], radius: 4))
        XCTAssertEqual(pieces.count, 2)
        XCTAssertTrue(pieces.allSatisfy { $0.style == .dashed })
    }

    private func makeEditor(_ pb: NSPasteboard) throws -> NotebookEditor {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        ed.pasteboard = pb
        return ed
    }

    func testClipboardRoundTripKeepsStyle() throws {
        let pb = NSPasteboard(name: NSPasteboard.Name("inknote.test.\(UUID().uuidString)"))
        addTeardownBlock { pb.releaseGlobally() }
        let ed = try makeEditor(pb)
        let pid = ed.notebook.pages[0].id
        let s = styled(.pencil)
        ed.addStroke(s, to: pid)
        ed.selection = InkSelection(pageID: pid, strokeIDs: [s.id], elementIDs: [])
        XCTAssertTrue(ed.copySelection())
        XCTAssertTrue(ed.pasteFromClipboard(onto: pid))
        let strokes = ed.notebook.pages[0].strokes
        XCTAssertEqual(strokes.count, 2)
        XCTAssertTrue(strokes.allSatisfy { $0.style == .pencil })
    }

    func testDuplicateAndRecolorKeepStyle() throws {
        let ed = try makeEditor(NSPasteboard(name: NSPasteboard.Name("inknote.test.\(UUID().uuidString)")))
        let pid = ed.notebook.pages[0].id
        let s = styled(.dashed)
        ed.addStroke(s, to: pid)
        ed.selection = InkSelection(pageID: pid, strokeIDs: [s.id], elementIDs: [])
        ed.duplicateSelection()
        ed.recolorSelection(RGBA(1, 0, 0, 1))
        let strokes = ed.notebook.pages[0].strokes
        XCTAssertEqual(strokes.count, 2)
        XCTAssertTrue(strokes.allSatisfy { $0.style == .dashed })
    }

    func testUndoRedoKeepsStyle() throws {
        let ed = try makeEditor(NSPasteboard(name: NSPasteboard.Name("inknote.test.\(UUID().uuidString)")))
        let pid = ed.notebook.pages[0].id
        let s = styled(.fountain)
        ed.addStroke(s, to: pid)
        ed.undo()
        XCTAssertTrue(ed.notebook.pages[0].strokes.isEmpty)
        ed.redo()
        XCTAssertEqual(ed.notebook.pages[0].strokes.first?.style, .fountain)
    }
}
