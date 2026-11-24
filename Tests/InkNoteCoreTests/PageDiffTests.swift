import XCTest
@testable import InkNoteCore

final class PageDiffTests: XCTestCase {
    private func canon(_ p: Page) -> String { Fixtures.canonical(p) }

    func testIdenticalPagesGiveNil() {
        var rng = SeededRNG(seed: 3)
        var p = Fixtures.blankPage()
        for _ in 0..<10 { p.strokes.append(Fixtures.randomStroke(&rng)) }
        XCTAssertNil(PageDiff.make(old: p, new: p))
    }

    func testAppendStrokeFastPath() {
        var rng = SeededRNG(seed: 4)
        var p = Fixtures.blankPage()
        for _ in 0..<5 { p.strokes.append(Fixtures.randomStroke(&rng)) }
        let before = p
        let s = Fixtures.randomStroke(&rng)
        let diff = PageDiff.appendStroke(s, at: p.strokes.count, pageID: p.id)
        p.strokes.append(s)
        let after = p
        diff.revert(&p)
        XCTAssertEqual(canon(p), canon(before))
        diff.apply(&p)
        XCTAssertEqual(canon(p), canon(after))
        // Khớp với make()
        let made = PageDiff.make(old: before, new: after)
        XCTAssertEqual(made?.addedStrokes.map(\.index), [5])
        XCTAssertEqual(made?.removedStrokes.count, 0)
    }

    func testRemoveFromMiddleRestoresOrder() throws {
        var rng = SeededRNG(seed: 5)
        var old = Fixtures.blankPage()
        for _ in 0..<8 { old.strokes.append(Fixtures.randomStroke(&rng)) }
        var new = old
        new.strokes.remove(at: 5)
        new.strokes.remove(at: 2)
        new.strokes.remove(at: 0)
        let diff = try XCTUnwrap(PageDiff.make(old: old, new: new))
        XCTAssertEqual(diff.removedStrokes.map(\.index), [0, 2, 5])
        XCTAssertTrue(diff.addedStrokes.isEmpty)
        var p = new
        diff.revert(&p)
        XCTAssertEqual(canon(p), canon(old))
        diff.apply(&p)
        XCTAssertEqual(canon(p), canon(new))
    }

    func testChangedContentCountsAsRemovedAndAdded() throws {
        var rng = SeededRNG(seed: 6)
        var old = Fixtures.blankPage()
        for _ in 0..<4 { old.strokes.append(Fixtures.randomStroke(&rng)) }
        var new = old
        new.strokes[1].color = RGBA(0.9, 0.1, 0.1)
        let diff = try XCTUnwrap(PageDiff.make(old: old, new: new))
        XCTAssertEqual(diff.removedStrokes.map(\.index), [1])
        XCTAssertEqual(diff.addedStrokes.map(\.index), [1])
        var p = new
        diff.revert(&p)
        XCTAssertEqual(p.strokes[1].color, old.strokes[1].color)
        diff.apply(&p)
        XCTAssertEqual(p.strokes[1].color, new.strokes[1].color)
    }

    func testReplaceStrokeWithPiecesInPlace() throws {
        var rng = SeededRNG(seed: 8)
        var old = Fixtures.blankPage()
        for _ in 0..<6 { old.strokes.append(Fixtures.randomStroke(&rng)) }
        var new = old
        let victim = new.strokes[3]
        let pieces = [Fixtures.stroke([(0, 0), (5, 5)]), Fixtures.stroke([(10, 10), (20, 20)])]
        _ = victim
        new.strokes.replaceSubrange(3...3, with: pieces)
        let diff = try XCTUnwrap(PageDiff.make(old: old, new: new))
        var p = new
        diff.revert(&p)
        XCTAssertEqual(canon(p), canon(old))
        diff.apply(&p)
        XCTAssertEqual(canon(p), canon(new))
    }

    func testElementsAndMeta() throws {
        var old = Fixtures.blankPage()
        let e1 = PageElement(frame: CGRect(x: 1, y: 2, width: 30, height: 40),
                             content: .text(TextContent(string: "a", fontSize: 16, color: .ink)))
        let e2 = PageElement(frame: CGRect(x: 5, y: 6, width: 10, height: 10), content: .image(asset: "x.png"))
        old.elements = [e1, e2]
        var new = old
        var edited = e1
        edited.content = .text(TextContent(string: "b", fontSize: 16, color: .ink))
        new.elements = [edited]
        new.background = .paper(.grid)
        new.paperColor = .cream
        new.size = CGSize(width: 100, height: 200)
        let diff = try XCTUnwrap(PageDiff.make(old: old, new: new))
        XCTAssertNotNil(diff.oldMeta)
        XCTAssertEqual(diff.newMeta?.size, CGSize(width: 100, height: 200))
        var p = new
        diff.revert(&p)
        XCTAssertEqual(canon(p), canon(old))
        diff.apply(&p)
        XCTAssertEqual(canon(p), canon(new))
    }

    func testInsertClampsOutOfRangeIndices() {
        let s = Fixtures.stroke([(0, 0), (1, 1)])
        let diff = PageDiff(pageID: UUID(), removedStrokes: [(index: 99, stroke: s)])
        var p = Fixtures.blankPage()
        diff.revert(&p)
        XCTAssertEqual(p.strokes.count, 1)
    }

    /// Ngẫu nhiên thuần (không qua editor): với từng bước, revert/apply phải đúng; và cả chuỗi diff cũng vậy.
    func testRandomMutationsRoundtripPureDiffs() {
        for seed in 1...8 {
            var rng = SeededRNG(seed: UInt64(seed))
            var page = Fixtures.blankPage()
            for _ in 0..<20 { page.strokes.append(Fixtures.randomStroke(&rng)) }
            let original = page
            var diffs: [PageDiff] = []
            for _ in 0..<120 {
                let old = page
                Self.randomMutation(&page, &rng)
                if let d = PageDiff.make(old: old, new: page) {
                    var back = page
                    d.revert(&back)
                    XCTAssertEqual(canon(back), canon(old), "revert seed \(seed)")
                    var fwd = old
                    d.apply(&fwd)
                    XCTAssertEqual(canon(fwd), canon(page), "apply seed \(seed)")
                    diffs.append(d)
                } else {
                    XCTAssertEqual(canon(old), canon(page))
                }
            }
            let final = page
            for d in diffs.reversed() { d.revert(&page) }
            XCTAssertEqual(canon(page), canon(original), "undo-all seed \(seed)")
            for d in diffs { d.apply(&page) }
            XCTAssertEqual(canon(page), canon(final), "redo-all seed \(seed)")
        }
    }

    /// Các thao tác tôn trọng bất biến "phần tử chung không đổi thứ tự".
    static func randomMutation(_ page: inout Page, _ rng: inout SeededRNG) {
        switch Int.random(in: 0..<9, using: &rng) {
        case 0, 1:
            page.strokes.append(Fixtures.randomStroke(&rng))
        case 2:
            guard !page.strokes.isEmpty else { return }
            page.strokes.remove(at: Int.random(in: 0..<page.strokes.count, using: &rng))
        case 3:   // tẩy từng phần: thay nét bằng các mảnh tại chỗ
            guard !page.strokes.isEmpty else { return }
            let i = Int.random(in: 0..<page.strokes.count, using: &rng)
            let v = page.strokes[i]
            let pieces = (0..<Int.random(in: 0...3, using: &rng)).map { _ in
                Stroke(kind: v.kind, color: v.color, width: v.width, points: Fixtures.points([(1, 1), (2, 2), (3, 3)]))
            }
            page.strokes.replaceSubrange(i...i, with: pieces)
        case 4:   // dịch chuyển: id mới tại chỗ
            guard !page.strokes.isEmpty else { return }
            let i = Int.random(in: 0..<page.strokes.count, using: &rng)
            page.strokes[i] = page.strokes[i].translated(by: CGSize(width: 5, height: 5))
        case 5:   // đổi màu: giữ id
            guard !page.strokes.isEmpty else { return }
            let i = Int.random(in: 0..<page.strokes.count, using: &rng)
            page.strokes[i].color = RGBA.penPalette[Int.random(in: 0..<RGBA.penPalette.count, using: &rng)]
        case 6:
            page.elements.append(PageElement(frame: CGRect(x: 1, y: 1, width: 50, height: 20),
                                             content: .text(TextContent(string: "t\(Int.random(in: 0...99, using: &rng))", fontSize: 14, color: .ink))))
        case 7:
            guard !page.elements.isEmpty else { return }
            let i = Int.random(in: 0..<page.elements.count, using: &rng)
            if Bool.random(using: &rng) {
                page.elements.remove(at: i)
            } else {
                page.elements[i].frame = page.elements[i].frame.offsetBy(dx: 3, dy: 3)
            }
        default:
            page.background = .paper(PaperStyle.allCases[Int.random(in: 0..<PaperStyle.allCases.count, using: &rng)])
        }
    }
}

/// Property test qua NotebookEditor: chuỗi thao tác thật → undo hết = ban đầu, redo hết = cuối.
@MainActor
final class EditorUndoPropertyTests: XCTestCase {
    private func makeEditor() throws -> NotebookEditor {
        let lib = LibraryStore(root: tempDir(), moveToTrash: false)
        let id = try lib.createNotebook(title: "p", style: .lined, size: .a4Portrait, paperColor: .white)
        return try NotebookEditor(id: id, library: lib)
    }

    private func runSequence(seed: UInt64, steps: Int) throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        var rng = SeededRNG(seed: seed)
        var history = [Fixtures.canonical(ed.notebook.pages[0])]

        func randomStrokeIDs(max k: Int) -> Set<UUID> {
            let strokes = ed.notebook.pages[0].strokes
            guard !strokes.isEmpty else { return [] }
            var ids = Set<UUID>()
            for _ in 0..<Int.random(in: 1...k, using: &rng) {
                ids.insert(strokes[Int.random(in: 0..<strokes.count, using: &rng)].id)
            }
            return ids
        }

        for _ in 0..<steps {
            switch Int.random(in: 0..<10, using: &rng) {
            case 0, 1, 2:
                ed.addStroke(Fixtures.randomStroke(&rng), to: pid)
            case 3:   // tẩy từng phần
                ed.eraserMode = .partial
                ed.beginGesture(on: pid)
                for _ in 0..<3 {
                    let p = CGPoint(x: CGFloat.random(in: 0...595, using: &rng), y: CGFloat.random(in: 0...842, using: &rng))
                    // Nhắm vào nét thật để chắc chắn có tác dụng.
                    let target = ed.notebook.pages[0].strokes.randomElement(using: &rng)?.points.first?.cg ?? p
                    _ = ed.erase(on: pid, samples: [target], radius: 8)
                }
                ed.endGesture()
            case 4:   // tẩy cả nét
                ed.eraserMode = .stroke
                ed.beginGesture(on: pid)
                if let t = ed.notebook.pages[0].strokes.randomElement(using: &rng)?.points.first?.cg {
                    _ = ed.erase(on: pid, samples: [t], radius: 6)
                }
                ed.endGesture()
            case 5:
                let ids = randomStrokeIDs(max: 4)
                ed.select(on: pid, strokes: ids, elements: [])
                ed.translateSelection(by: CGSize(width: 7, height: -3))
            case 6:
                let ids = randomStrokeIDs(max: 4)
                ed.select(on: pid, strokes: ids, elements: [])
                ed.recolorSelection(RGBA.penPalette[Int.random(in: 0..<RGBA.penPalette.count, using: &rng)])
            case 7:
                let ids = randomStrokeIDs(max: 3)
                ed.select(on: pid, strokes: ids, elements: [])
                ed.deleteSelection()
            case 8:
                let ids = randomStrokeIDs(max: 3)
                let els = Set(ed.notebook.pages[0].elements.prefix(1).map(\.id))
                ed.select(on: pid, strokes: ids, elements: els)
                ed.duplicateSelection()
            default:   // văn bản: tạo mới hoặc sửa phần tử có sẵn
                let existing = ed.notebook.pages[0].elements.randomElement(using: &rng)
                let tc = TextContent(string: "chữ \(Int.random(in: 0...999, using: &rng))", fontSize: 16, color: .ink)
                ed.commitText(on: pid, id: existing?.id ?? UUID(), content: tc,
                              frame: CGRect(x: 20, y: 30, width: 200, height: 24))
            }
            ed.clearSelection()
            let c = Fixtures.canonical(ed.notebook.pages[0])
            if c != history.last { history.append(c) }
        }

        XCTAssertGreaterThan(history.count, 10, "seed \(seed) quá ít thay đổi")
        var undone = 0
        while ed.canUndo {
            ed.undo()
            undone += 1
            XCTAssertEqual(Fixtures.canonical(ed.notebook.pages[0]), history[history.count - 1 - undone],
                           "undo bước \(undone) seed \(seed)")
        }
        XCTAssertEqual(undone, history.count - 1, "số bước undo seed \(seed)")
        XCTAssertEqual(Fixtures.canonical(ed.notebook.pages[0]), history[0])
        var redone = 0
        while ed.canRedo {
            ed.redo()
            redone += 1
            XCTAssertEqual(Fixtures.canonical(ed.notebook.pages[0]), history[redone], "redo bước \(redone) seed \(seed)")
        }
        XCTAssertEqual(redone, undone)
        XCTAssertEqual(Fixtures.canonical(ed.notebook.pages[0]), history.last)
    }

    func testRandomEditorOperationsUndoRedoProperty() throws {
        for seed in 1...6 { try runSequence(seed: UInt64(seed), steps: 120) }
    }

    func testUndoLimitIs300() throws {
        let ed = try makeEditor()
        let pid = ed.notebook.pages[0].id
        var rng = SeededRNG(seed: 99)
        for _ in 0..<320 { ed.addStroke(Fixtures.randomStroke(&rng), to: pid) }
        var n = 0
        while ed.canUndo { ed.undo(); n += 1 }
        XCTAssertEqual(n, 300)
        XCTAssertEqual(ed.notebook.pages[0].strokes.count, 20)
    }
}
