import AppKit
import XCTest
@testable import InkNoteCore

@MainActor
private final class StyleHost: PageCanvasHost {
    let pageID: UUID
    var handled: [TextStyleChange] = []
    var rects: [CGRect?] = []
    var accepts: Bool
    init(_ id: UUID, accepts: Bool) { pageID = id; self.accepts = accepts }
    func setNeedsRedraw(_ rect: CGRect?) { rects.append(rect) }
    func commitTextEditing() {}
    func toolChanged() {}
    func applyTextStyle(_ change: TextStyleChange) -> Bool {
        guard accepts else { return false }
        handled.append(change); return true
    }
}

@MainActor
final class TextStyleRoutingTests: XCTestCase {
    private var lib: LibraryStore!
    override func setUp() async throws { lib = LibraryStore(root: tempDir("lib"), moveToTrash: false) }

    private func setup(text: String = "Xin chào") throws -> (NotebookEditor, UUID, PageElement) {
        let id = try lib.createWhiteboard(title: "b")
        let ed = try NotebookEditor(id: id, library: lib)
        let pid = ed.notebook.pages[0].id
        let el = PageElement(frame: CGRect(x: 100, y: 100, width: 200, height: 60),
                             content: .text(TextContent(string: text, fontSize: 16, color: .ink)))
        ed.mutatePage(pid) { $0.elements.append(el) }
        return (ed, pid, el)
    }

    private func content(_ ed: NotebookEditor, _ pid: UUID) -> TextContent? {
        guard case .text(let tc) = ed.page(pid)?.elements.first?.content else { return nil }
        return tc
    }

    func testRoutesToEditingHostFirst() throws {
        let (ed, pid, el) = try setup()
        let host = StyleHost(pid, accepts: true)
        ed.register(host)
        ed.select(on: pid, strokes: [], elements: [el.id])
        ed.applyTextStyle(.bold)
        XCTAssertEqual(host.handled, [.bold])
        XCTAssertEqual(ed.page(pid)?.elements.first, el)
    }

    func testAppliesToSelectedBoxesWithUndo() throws {
        let (ed, pid, el) = try setup()
        ed.register(StyleHost(pid, accepts: false))
        ed.select(on: pid, strokes: [], elements: [el.id])
        XCTAssertEqual(ed.selectedTextElements().map(\.element.id), [el.id])
        ed.applyTextStyle(.bold)
        let tc = try XCTUnwrap(content(ed, pid))
        XCTAssertTrue(tc.effectiveRuns().allSatisfy(\.style.bold))
        ed.undo()
        XCTAssertEqual(ed.page(pid)?.elements.first, el)
    }

    func testHighlightOnSelectedBoxCoversWholeTextAndDirtiesVisualBounds() throws {
        let (ed, pid, el) = try setup()
        let host = StyleHost(pid, accepts: false)
        ed.register(host)
        ed.select(on: pid, strokes: [], elements: [el.id])
        host.rects.removeAll()
        let y = RGBA(1, 0.95, 0.6)
        ed.applyTextStyle(.highlight(y))
        let now = try XCTUnwrap(ed.page(pid)?.elements.first)
        XCTAssertNil(content(ed, pid)?.fill)
        XCTAssertEqual(content(ed, pid)?.styles(in: nil).highlight, .uniform(y))
        XCTAssertEqual(ed.textStyle.current.highlight, .uniform(y))
        let dirty = try XCTUnwrap(host.rects.compactMap { $0 }.reduce(CGRect.null) { $0.union($1) })
        XCTAssertTrue(dirty.contains(now.visualBounds))
        // bấm lại cùng màu = bỏ tô (có hoàn tác như mọi đổi kiểu)
        ed.applyTextStyle(.highlight(y))
        XCTAssertEqual(content(ed, pid)?.styles(in: nil).highlight, .off)
        // đổi cỡ lớn → khung tự cao lên để không che chữ
        ed.applyTextStyle(.fontSize(48))
        let tall = try XCTUnwrap(ed.page(pid)?.elements.first)
        XCTAssertGreaterThanOrEqual(tall.frame.height, TextMetrics.contentHeight(try XCTUnwrap(content(ed, pid)), width: tall.frame.width))
    }

    func testDefaultsWhenNothingSelected() throws {
        let (ed, pid, _) = try setup()
        ed.clearSelection()
        ed.applyTextStyle(.fontSize(32))
        ed.applyTextStyle(.align(.center))
        XCTAssertEqual(ed.textDefaults.fontSize, 32)
        XCTAssertEqual(ed.textDefaults.align, .center)
        XCTAssertEqual(ed.textSize, 32)
        XCTAssertEqual(ed.textDefaults.string, "")
        XCTAssertEqual(content(ed, pid)?.fontSize, 16)
        XCTAssertEqual(ed.textStyle.current.fontSize, 32)
        XCTAssertEqual(ed.textStyle.align, .center)
    }

    func testStateReflectsSelection() throws {
        let (ed, pid, el) = try setup()
        ed.mutatePage(pid) { p in
            if case .text(let tc) = p.elements[0].content {
                var t = tc.applying(.bold, to: nil); t.fill = RGBA(1, 0, 0); t.align = .right
                p.elements[0].content = .text(t)
            }
        }
        ed.select(on: pid, strokes: [], elements: [el.id])
        XCTAssertTrue(ed.textStyle.current.bold)
        XCTAssertEqual(ed.textStyle.current.fontSize, 16)
        XCTAssertEqual(ed.textStyle.current.highlight, .off)
        XCTAssertEqual(ed.textStyle.align, .right)
        ed.clearSelection()
        XCTAssertFalse(ed.textStyle.current.bold)
    }

    func testRecolorSelectionColorsRunsToo() throws {
        let (ed, pid, el) = try setup()
        ed.mutatePage(pid) { p in
            if case .text(let tc) = p.elements[0].content {
                p.elements[0].content = .text(tc.applying(.bold, to: NSRange(location: 0, length: 2)))
            }
        }
        ed.select(on: pid, strokes: [], elements: [el.id])
        ed.recolorSelection(RGBA(1, 0, 0))
        XCTAssertTrue(try XCTUnwrap(content(ed, pid)).effectiveRuns().allSatisfy { $0.style.color == RGBA(1, 0, 0) })
    }
}
