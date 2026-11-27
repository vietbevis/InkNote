import AppKit
import XCTest
@testable import InkNoteCore

@MainActor
final class ClipboardTests: XCTestCase {
    private var lib: LibraryStore!
    private var pb: NSPasteboard!

    override func setUp() async throws {
        lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        pb = NSPasteboard(name: NSPasteboard.Name("inknote.test.\(UUID().uuidString)"))
        let board = pb!
        addTeardownBlock { board.releaseGlobally() }
    }

    private func makeEditor() throws -> NotebookEditor {
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        ed.pasteboard = pb
        ed.mutatePages { $0.append(Page(size: $0[0].size, background: .paper(.lined))) }
        return ed
    }

    private func pngData(_ side: Int = 8) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    /// Một nét + một khung chữ trên trang 0, đã chọn.
    private func seed(_ ed: NotebookEditor) -> (page: UUID, stroke: Stroke, element: PageElement) {
        let pid = ed.notebook.pages[0].id
        let s = Fixtures.line(from: 100, to: 200, y: 300)
        ed.addStroke(s, to: pid)
        let el = PageElement(frame: CGRect(x: 120, y: 350, width: 80, height: 30),
                             content: .text(TextContent(string: "abc", fontSize: 16, color: .ink)))
        ed.mutatePage(pid) { $0.elements.append(el) }
        ed.selection = InkSelection(pageID: pid, strokeIDs: [s.id], elementIDs: [el.id])
        return (pid, s, el)
    }

    func testRoundTripPayload() throws {
        let ed = try makeEditor()
        let (pid, s, el) = seed(ed)
        let p = InkClipboard.Payload(sourceNotebook: ed.notebook.id, sourcePage: pid, bounds: CGRect(x: 1, y: 2, width: 3, height: 4),
                                     strokes: [s], elements: [el], images: ["a.png": Data([1, 2, 3])])
        InkClipboard.write(p, png: nil, to: pb)
        XCTAssertEqual(InkClipboard.read(from: pb), p)

        var bad = p; bad.version = 2
        InkClipboard.write(bad, png: nil, to: pb)
        XCTAssertNil(InkClipboard.read(from: pb))

        pb.clearContents()
        pb.setData(Data("không phải json".utf8), forType: InkClipboard.type)
        XCTAssertNil(InkClipboard.read(from: pb))
        pb.clearContents()
        XCTAssertNil(InkClipboard.read(from: pb))
    }

    func testCopyWritesInkTypeAndPNG() throws {
        let ed = try makeEditor()
        _ = seed(ed)
        XCTAssertTrue(ed.canCopySelection)
        XCTAssertTrue(ed.copySelection())
        XCTAssertTrue(pb.types?.contains(InkClipboard.type) ?? false)
        XCTAssertTrue(pb.types?.contains(.png) ?? false)
        let img = try XCTUnwrap(NSImage(data: try XCTUnwrap(pb.data(forType: .png))))
        XCTAssertGreaterThan(img.size.width, 0)
        XCTAssertGreaterThan(img.size.height, 0)
        XCTAssertTrue(ed.pasteboardHasPastable)
    }

    func testPNGIsTransparentWithoutPaper() throws {
        let ed = try makeEditor()
        _ = seed(ed)
        ed.copySelection()
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(pb.data(forType: .png))))
        let corner = try XCTUnwrap(rep.colorAt(x: 0, y: 0))
        XCTAssertEqual(corner.alphaComponent, 0, accuracy: 0.001)
    }

    func testPNGIsCappedForHugeSelection() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        let s = Fixtures.stroke([(0, 0), (20000, 20000)])
        ed.addStroke(s, to: pid)
        ed.selection = InkSelection(pageID: pid, strokeIDs: [s.id], elementIDs: [])
        XCTAssertTrue(ed.copySelection())
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(pb.data(forType: .png))))
        XCTAssertLessThanOrEqual(max(rep.pixelsWide, rep.pixelsHigh), 4096)
        XCTAssertGreaterThan(rep.pixelsWide, 0)
    }

    func testCutKeepsUncopiedUnreadableImage() throws {
        let ed = try makeEditor()
        let (pid, s, _) = seed(ed)
        let name = try ed.assets.add(data: pngData(), ext: "png")
        ed.addImageElement(named: name, size: CGSize(width: 40, height: 40), to: pid, at: CGPoint(x: 300, y: 500))
        let imgID = try XCTUnwrap(ed.page(pid)?.elements.last?.id)
        let textID = try XCTUnwrap(ed.page(pid)?.elements.first?.id)
        ed.selection = InkSelection(pageID: pid, strokeIDs: [s.id], elementIDs: [imgID, textID])
        try FileManager.default.removeItem(at: ed.assets.url(for: name))
        XCTAssertTrue(ed.cutSelection())
        XCTAssertEqual(ed.page(pid)?.strokes.count, 0)
        XCTAssertEqual(ed.page(pid)?.elements.map(\.id), [imgID])
        ed.undo()
        XCTAssertEqual(ed.page(pid)?.strokes.count, 1)
        XCTAssertEqual(ed.page(pid)?.elements.count, 2)
    }

    func testPasteOtherPageKeepsPositionAndFreshIDs() throws {
        let ed = try makeEditor()
        let (_, s, el) = seed(ed)
        ed.copySelection()
        let target = ed.notebook.pages[1].id
        XCTAssertTrue(ed.pasteFromClipboard(onto: target))
        let pg = try XCTUnwrap(ed.page(target))
        let ns = try XCTUnwrap(pg.strokes.first), ne = try XCTUnwrap(pg.elements.first)
        XCTAssertEqual(ns.points, s.points)
        XCTAssertEqual(ne.frame, el.frame)
        XCTAssertNotEqual(ns.id, s.id)
        XCTAssertNotEqual(ne.id, el.id)
        XCTAssertEqual(ed.selection, InkSelection(pageID: target, strokeIDs: [ns.id], elementIDs: [ne.id]))
        XCTAssertEqual(ed.tool, .lasso)
    }

    func testPasteSamePageOffsetsAndRepeats() throws {
        let ed = try makeEditor()
        let (pid, s, _) = seed(ed)
        ed.copySelection()
        XCTAssertTrue(ed.pasteFromClipboard(onto: pid))
        XCTAssertTrue(ed.pasteFromClipboard(onto: pid))
        let strokes = try XCTUnwrap(ed.page(pid)).strokes
        XCTAssertEqual(strokes.count, 3)
        XCTAssertEqual(strokes[1].points[0].x, s.points[0].x + 16, accuracy: 0.001)
        XCTAssertEqual(strokes[1].points[0].y, s.points[0].y + 16, accuracy: 0.001)
        XCTAssertEqual(strokes[2].points[0].x, s.points[0].x + 32, accuracy: 0.001)
        XCTAssertEqual(strokes[2].points[0].y, s.points[0].y + 32, accuracy: 0.001)
    }

    func testPasteIsOneUndoStep() throws {
        let ed = try makeEditor()
        _ = seed(ed)
        ed.copySelection()
        let target = ed.notebook.pages[1].id
        XCTAssertTrue(ed.pasteFromClipboard(onto: target))
        XCTAssertEqual(ed.page(target)?.strokes.count, 1)
        ed.undo()
        XCTAssertEqual(ed.page(target)?.strokes.count, 0)
        XCTAssertEqual(ed.page(target)?.elements.count, 0)
    }

    func testCutIsOneUndoStep() throws {
        let ed = try makeEditor()
        let (pid, s, el) = seed(ed)
        XCTAssertTrue(ed.cutSelection())
        XCTAssertEqual(ed.page(pid)?.strokes.count, 0)
        XCTAssertEqual(ed.page(pid)?.elements.count, 0)
        XCTAssertNotNil(InkClipboard.read(from: pb))
        ed.undo()
        XCTAssertEqual(ed.page(pid)?.strokes.map(\.id), [s.id])
        XCTAssertEqual(ed.page(pid)?.elements.map(\.id), [el.id])
    }

    func testPasteImageIntoOtherNotebook() throws {
        let a = try makeEditor()
        let pid = a.notebook.pages[0].id
        let data = pngData()
        let name = try a.assets.add(data: data, ext: "png")
        a.addImageElement(named: name, size: CGSize(width: 40, height: 40), to: pid, at: CGPoint(x: 200, y: 200))
        XCTAssertTrue(a.copySelection())
        XCTAssertTrue(a.close())

        let b = try makeEditor()
        let target = b.notebook.pages[0].id
        XCTAssertTrue(b.pasteFromClipboard(onto: target))
        let el = try XCTUnwrap(b.page(target)?.elements.first)
        guard case .image(let newName) = el.content else { return XCTFail("expected image") }
        XCTAssertNotEqual(newName, name)
        XCTAssertEqual(try Data(contentsOf: b.assets.url(for: newName)), data)
    }

    func testPastePrefersInkOverPNG() throws {
        let ed = try makeEditor()
        _ = seed(ed)
        ed.copySelection()
        XCTAssertTrue(pb.types?.contains(.png) ?? false)
        let target = ed.notebook.pages[1].id
        XCTAssertTrue(ed.pasteFromClipboard(onto: target))
        let pg = try XCTUnwrap(ed.page(target))
        XCTAssertEqual(pg.strokes.count, 1, "payload InkNote, không phải ảnh PNG")
        XCTAssertEqual(pg.elements.count, 1)
        if case .image = pg.elements[0].content { XCTFail("PNG won over the ink payload") }
    }

    func testPasteTextWithPDFMakesTextBox() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        pb.clearContents()
        pb.setString("xin chào", forType: .string)
        pb.setData(Fixtures.pdf(pages: 1), forType: .pdf)
        XCTAssertTrue(ed.pasteFromClipboard(onto: pid))
        let els = try XCTUnwrap(ed.page(pid)).elements
        XCTAssertEqual(els.count, 1)
        guard case .text(let tc) = els[0].content else { return XCTFail("expected text element") }
        XCTAssertEqual(tc.string, "xin chào")
    }

    func testPasteImageWithURLStringMakesImage() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        pb.clearContents()
        pb.setString("https://example.com/a.png", forType: .string)
        pb.setData(pngData(), forType: .png)
        XCTAssertTrue(ed.pasteFromClipboard(onto: pid))
        let els = try XCTUnwrap(ed.page(pid)).elements
        XCTAssertEqual(els.count, 1)
        guard case .image = els[0].content else { return XCTFail("expected image element") }
    }

    func testPasteImageOnlyStillMakesImage() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        pb.clearContents()
        pb.setData(pngData(), forType: .png)
        XCTAssertTrue(ed.pasteFromClipboard(onto: pid))
        guard case .image = try XCTUnwrap(ed.page(pid)?.elements.first).content else { return XCTFail("expected image") }
    }

    func testPlacementClampsToPage() {
        let size = CGSize(width: 595, height: 842)
        let b = CGRect(x: 500, y: 800, width: 80, height: 40)
        let d = InkClipboard.placement(bounds: b, targetPageSize: size, viewportCenter: nil, samePage: true, repeatCount: 1)
        XCTAssertEqual(d.width, 595 - 80 - 500, accuracy: 0.001)
        XCTAssertEqual(d.height, 842 - 40 - 800, accuracy: 0.001)
        let free = InkClipboard.placement(bounds: CGRect(x: 10, y: 10, width: 50, height: 50), targetPageSize: size,
                                          viewportCenter: nil, samePage: true, repeatCount: 2)
        XCTAssertEqual(free, CGSize(width: 32, height: 32))
        let other = InkClipboard.placement(bounds: b, targetPageSize: size, viewportCenter: nil, samePage: false, repeatCount: 0)
        XCTAssertEqual(other, .zero)
    }

    func testPlacementOversizePinsOrigin() {
        let d = InkClipboard.placement(bounds: CGRect(x: 30, y: 40, width: 900, height: 1200),
                                       targetPageSize: CGSize(width: 595, height: 842),
                                       viewportCenter: nil, samePage: false, repeatCount: 0)
        XCTAssertEqual(d, CGSize(width: -30, height: -40))
    }

    func testPlacementBoardCentres() {
        let b = CGRect(x: 0, y: 0, width: 100, height: 60)
        let d = InkClipboard.placement(bounds: b, targetPageSize: nil, viewportCenter: CGPoint(x: 500, y: 400),
                                       samePage: true, repeatCount: 0)
        XCTAssertEqual(d, CGSize(width: 450, height: 370))
        let r = InkClipboard.placement(bounds: b, targetPageSize: nil, viewportCenter: CGPoint(x: 500, y: 400),
                                       samePage: true, repeatCount: 2)
        XCTAssertEqual(r, CGSize(width: 482, height: 402))
        XCTAssertEqual(InkClipboard.placement(bounds: b, targetPageSize: nil, viewportCenter: nil, samePage: false, repeatCount: 0), .zero)
    }
}
