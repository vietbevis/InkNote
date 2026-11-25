import AppKit
import XCTest
@testable import InkNoteCore

@MainActor
private final class StyleHost: PageCanvasHost {
    let pageID: UUID
    var handled: [TextStyleChange] = []
    var rects: [CGRect?] = []
    var accepts: Bool
    /// Giống host thật: sau khi áp lệnh, đẩy kiểu trộn mới vào thanh tuỳ chọn.
    var afterApply: ((TextStyleChange) -> Void)?
    init(_ id: UUID, accepts: Bool) { pageID = id; self.accepts = accepts }
    func setNeedsRedraw(_ rect: CGRect?) { rects.append(rect) }
    func commitTextEditing() {}
    func toolChanged() {}
    func applyTextStyle(_ change: TextStyleChange) -> Bool {
        guard accepts else { return false }
        handled.append(change); afterApply?(change); return true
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
    // MARK: Nhiều hộp chọn cùng lúc: bật/tắt quyết định một lần cho cả nhóm

    /// Hai hộp: A đã có kiểu (`prepare`), B chưa. Trả editor, trang và id theo thứ tự A, B.
    private func twoBoxes(prepare: (TextContent) -> TextContent) throws -> (NotebookEditor, UUID, [UUID]) {
        let (ed, pid, a) = try setup(text: "Hộp A")
        let b = PageElement(frame: CGRect(x: 100, y: 300, width: 200, height: 60),
                            content: .text(TextContent(string: "Hộp B", fontSize: 16, color: .ink)))
        ed.mutatePage(pid) { p in
            p.elements.append(b)
            if case .text(let tc) = p.elements[0].content { p.elements[0].content = .text(prepare(tc)) }
        }
        ed.register(StyleHost(pid, accepts: false))
        ed.select(on: pid, strokes: [], elements: [a.id, b.id])
        return (ed, pid, [a.id, b.id])
    }

    private func styles(_ ed: NotebookEditor, _ pid: UUID, _ ids: [UUID]) -> [MixedTextStyle] {
        ids.compactMap { id in
            guard case .text(let tc) = ed.page(pid)?.elements.first(where: { $0.id == id })?.content else { return nil }
            return tc.styles(in: nil)
        }
    }

    func testHighlightOnSeveralBoxesTurnsAllOnThenAllOff() throws {
        let y = RGBA(1, 0.95, 0.6)
        let (ed, pid, ids) = try twoBoxes { $0.applying(.highlight(y), to: nil) }
        XCTAssertEqual(ed.textStyle.current.highlight, .mixed)
        ed.applyTextStyle(.highlight(y))
        XCTAssertEqual(styles(ed, pid, ids).map(\.highlight), [.uniform(y), .uniform(y)], "không được đổi chỗ màu giữa các hộp")
        XCTAssertEqual(ed.textStyle.current.highlight, .uniform(y))
        ed.applyTextStyle(.highlight(y))
        XCTAssertEqual(styles(ed, pid, ids).map(\.highlight), [.off, .off])
        // Một hộp khác màu → bấm màu mới phủ cả hai.
        let blue = RGBA(0.8, 0.9, 1)
        ed.applyTextStyle(.highlight(y))
        ed.applyTextStyle(.highlight(blue))
        XCTAssertEqual(styles(ed, pid, ids).map(\.highlight), [.uniform(blue), .uniform(blue)])
    }

    func testBoldItalicUnderlineOnSeveralBoxesTurnAllOnThenAllOff() throws {
        for (change, flag) in [(TextStyleChange.bold, \MixedTextStyle.bold), (.italic, \.italic), (.underline, \.underline)] {
            let (ed, pid, ids) = try twoBoxes { $0.applying(change, to: nil) }
            ed.applyTextStyle(change)
            XCTAssertEqual(styles(ed, pid, ids).map { $0[keyPath: flag] }, [true, true], "\(change)")
            ed.applyTextStyle(change)
            XCTAssertEqual(styles(ed, pid, ids).map { $0[keyPath: flag] }, [false, false], "\(change)")
        }
    }
    func testSelectionHasTextFollowsSelection() throws {
        let (ed, pid, el) = try setup()
        XCTAssertFalse(ed.selectionHasText)
        ed.select(on: pid, strokes: [], elements: [el.id])
        XCTAssertTrue(ed.selectionHasText)
        ed.select(on: pid, strokes: [UUID()], elements: [])
        XCTAssertFalse(ed.selectionHasText)
        ed.select(on: pid, strokes: [], elements: [el.id])
        ed.deleteSelection()
        XCTAssertFalse(ed.selectionHasText)
        ed.undo()
        ed.select(on: pid, strokes: [], elements: [el.id])
        ed.mutatePage(pid) { $0.elements.removeAll() }
        XCTAssertFalse(ed.selectionHasText, "hộp chữ bị xoá (vd. hoàn tác) thì không còn chữ trong vùng chọn")
    }

    // MARK: - Kiểu hộp chữ mới = kiểu người dùng chọn gần nhất

    func testSelectedBoxChangesBecomeNewBoxDefaults() throws {
        let (ed, pid, el) = try setup()
        ed.select(on: pid, strokes: [], elements: [el.id])
        let red = RGBA(1, 0, 0, 1)
        ed.applyTextStyle(.fontSize(32)); ed.applyTextStyle(.bold); ed.applyTextStyle(.color(red)); ed.applyTextStyle(.align(.center))
        XCTAssertEqual(ed.textDefaults.fontSize, 32)
        XCTAssertTrue(ed.textDefaults.bold)
        XCTAssertEqual(ed.textDefaults.color, red)
        XCTAssertEqual(ed.textDefaults.align, .center)
    }

    func testEditingHostChangesBecomeNewBoxDefaults() throws {
        let (ed, pid, _) = try setup()
        let host = StyleHost(pid, accepts: true)
        host.afterApply = { [unowned ed] c in
            var m = ed.textStyle.current
            switch c {
            case .bold: m.bold.toggle()
            case .fontSize(let v): m.fontSize = v
            default: break
            }
            ed.textStyle.setIfChanged(current: m, align: ed.textStyle.align)
        }
        ed.register(host)
        ed.applyTextStyle(.fontSize(40)); ed.applyTextStyle(.bold)
        XCTAssertEqual(ed.textDefaults.fontSize, 40)
        XCTAssertTrue(ed.textDefaults.bold)
        // chỉ lệnh của người dùng mới đổi mặc định: đổi kiểu hiển thị thanh (chọn hộp khác) không ghi đè
        ed.textStyle.setIfChanged(current: MixedTextStyle(fontSize: 10, color: .ink), align: .left)
        XCTAssertEqual(ed.textDefaults.fontSize, 40)
    }

    func testSelectingBoxDoesNotOverwriteDefaults() throws {
        let (ed, pid, el) = try setup()
        ed.applyTextStyle(.fontSize(32))
        ed.select(on: pid, strokes: [], elements: [el.id])
        ed.refreshTextStyleState()
        XCTAssertEqual(ed.textDefaults.fontSize, 32)
    }
}
