import AppKit
import XCTest
@testable import InkNoteCore

/// Nhật ký ghi nối (`journal.bin`): mỗi lần lưu chỉ ghi phần đổi, đọc lại = base + replay.
@MainActor
final class JournalTests: XCTestCase {
    private var journalURL: (URL) -> URL { { $0.appendingPathComponent(NotebookJournal.fileName) } }

    // MARK: Helpers

    /// So sánh hai sổ qua bản mã hoá JSON (khoá sắp xếp, bỏ `journalBase`): điểm được ghi Float32 ở cả hai phía.
    private func encoded(_ nb: Notebook) throws -> Data {
        var n = nb
        n.journalBase = nil
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(n)
    }

    private func assertSame(_ a: Notebook, _ b: Notebook, _ msg: String = "", file: StaticString = #filePath, line: UInt = #line) throws {
        let da = try encoded(a), db = try encoded(b)
        if da != db {
            XCTAssertEqual(a.title, b.title, msg, file: file, line: line)
            XCTAssertEqual(a.pages.map(\.id), b.pages.map(\.id), msg, file: file, line: line)
            for (pa, pb) in zip(a.pages, b.pages) {
                XCTAssertEqual(pa.strokes.map(\.id), pb.strokes.map(\.id), "\(msg) strokes", file: file, line: line)
                XCTAssertEqual(pa.elements, pb.elements, "\(msg) elements", file: file, line: line)
            }
            XCTFail("notebooks differ \(msg)", file: file, line: line)
        }
    }

    private func notebook(pages: Int = 2, strokes: Int = 3, seed: UInt64 = 1, kind: NotebookKind = .notebook) -> Notebook {
        var rng = SeededRNG(seed: seed)
        var ps: [Page] = []
        for _ in 0..<pages {
            var p = Fixtures.blankPage()
            for _ in 0..<strokes { p.strokes.append(Fixtures.randomStroke(&rng)) }
            ps.append(p)
        }
        return Notebook(id: UUID(), title: "J", created: Date(timeIntervalSince1970: 1_700_000_000),
                        modified: Date(timeIntervalSince1970: 1_700_000_100), pages: ps, kind: kind)
    }

    /// Writer như editor dùng: trạng thái lấy từ lần đọc đĩa, và `nb` được thay bằng đúng bản vừa đọc
    /// (như editor mở sổ: điểm đã qua Float32), sau khi kiểm tra nó bằng bản trong bộ nhớ.
    private func writer(_ dir: URL, _ nb: inout Notebook, file: StaticString = #filePath, line: UInt = #line) throws -> NotebookJournalWriter {
        let p = try NotebookIO.readPersisted(from: dir)
        try assertSame(p.notebook, nb, "đọc lại trước khi mở writer", file: file, line: line)
        nb = p.notebook
        return NotebookJournalWriter(folder: dir, persisted: p)
    }

    private func fileSize(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func text(_ s: String, at p: CGPoint) -> PageElement {
        PageElement(frame: CGRect(x: p.x, y: p.y, width: 120, height: 24),
                    content: .text(TextContent(string: s, fontSize: 16, color: .ink)))
    }

    // MARK: Basic append / replay

    func testSingleStrokeSaveAppendsSmallRecordAndReadsBack() throws {
        let dir = tempDir()
        var nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let baseBefore = try Data(contentsOf: dir.appendingPathComponent("notebook.json"))
        let w = try writer(dir, &nb)
        nb.pages[0].strokes.append(Fixtures.line(from: 0, to: 100, y: 40))
        nb.modified = Date(timeIntervalSince1970: 1_700_000_200)
        let r = try w.save(nb, thumbnail: Data([9]))
        guard case .appended(let bytes) = r else { return XCTFail("phải ghi nối, được \(r)") }
        XCTAssertLessThan(bytes, 2_000)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("notebook.json")), baseBefore, "base không bị ghi lại")
        XCTAssertTrue(exists(journalURL(dir)))
        try assertSame(try NotebookIO.read(from: dir), nb)
        // meta.json + thumb.png vẫn được ghi như trước.
        let meta = try NotebookIO.readMeta(from: dir)
        XCTAssertEqual(meta.modified, nb.modified)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("thumb.png")), Data([9]))
    }

    func testBaseKeepsOptionalJournalBaseKeyAndStaysDecodableByOldShape() throws {
        let dir = tempDir()
        let nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("notebook.json"))) as? [String: Any])
        XCTAssertNotNil(obj["journalBase"] as? String)
        XCTAssertNotNil(obj["pages"])
        // Hai lần ghi đầy đủ → hai id khác nhau.
        let id1 = try NotebookIO.readPersisted(from: dir).baseID
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let id2 = try NotebookIO.readPersisted(from: dir).baseID
        XCTAssertNotNil(id1)
        XCTAssertNotEqual(id1, id2)
    }

    func testFullWriteDeletesJournal() throws {
        let dir = tempDir()
        var nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        nb.pages[0].strokes.removeLast()
        _ = try w.save(nb, thumbnail: nil)
        XCTAssertTrue(exists(journalURL(dir)))
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        XCTAssertFalse(exists(journalURL(dir)))
        try assertSame(try NotebookIO.read(from: dir), nb)
    }

    func testUnchangedSaveAppendsNothing() throws {
        let dir = tempDir()
        var nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        XCTAssertEqual(try w.save(nb, thumbnail: nil), .unchanged)
        XCTAssertFalse(exists(journalURL(dir)))
    }

    // MARK: Strict diff

    func testStrictDiffPersistsMovedPointsWithSameIDAndCount() throws {
        let dir = tempDir()
        var nb = notebook(pages: 1, strokes: 0)
        let s = Fixtures.line(from: 0, to: 100, y: 10)
        nb.pages[0].strokes = [s]
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        let moved = Stroke(id: s.id, kind: s.kind, color: s.color, width: s.width,
                           points: s.points.map { InkPoint(x: $0.x, y: $0.y + 50, pressure: $0.pressure) })
        XCTAssertNil(PageDiff.make(old: nb.pages[0], new: { var p = nb.pages[0]; p.strokes = [moved]; return p }()),
                     "PageDiff (undo) coi là giống — persistence không được dựa vào nó")
        nb.pages[0].strokes = [moved]
        guard case .appended = try w.save(nb, thumbnail: nil) else { return XCTFail() }
        let back = try NotebookIO.read(from: dir)
        XCTAssertEqual(back.pages[0].strokes[0].points.first?.y, 60)
        try assertSame(back, nb)
    }

    func testStrictDiffPersistsStyleAndWidthChanges() throws {
        let dir = tempDir()
        var nb = notebook(pages: 1, strokes: 2)
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        nb.pages[0].strokes[0].style = .pencil
        nb.pages[0].strokes[1].width = 33
        _ = try w.save(nb, thumbnail: nil)
        let back = try NotebookIO.read(from: dir)
        XCTAssertEqual(back.pages[0].strokes[0].style, .pencil)
        XCTAssertEqual(back.pages[0].strokes[1].width, 33)
    }

    func testReorderedStrokesFallBackToFullPageAndStayCorrect() throws {
        let dir = tempDir()
        var nb = notebook(pages: 2, strokes: 5)
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        nb.pages[1].strokes.reverse()
        nb.pages[1].elements = [text("a", at: .zero), text("b", at: CGPoint(x: 5, y: 5))]
        _ = try w.save(nb, thumbnail: nil)
        nb.pages[1].elements.reverse()
        _ = try w.save(nb, thumbnail: nil)
        try assertSame(try NotebookIO.read(from: dir), nb)
    }

    // MARK: Random round trip

    private enum Op: CaseIterable {
        case addStroke, eraseStroke, splitStroke, lassoMoveInPlace, lassoMoveToEnd, recolor, nudgePoints
        case addText, addImage, moveElement, resizeElement, editText, deleteElement
        case addPage, deletePage, reorderPages, pageMeta, title, reorderStrokes, noop, reopen
    }

    private func randomEdit(_ nb: inout Notebook, _ rng: inout SeededRNG, op: Op) {
        func pageIndex() -> Int { Int.random(in: 0..<nb.pages.count, using: &rng) }
        switch op {
        case .addStroke:
            let i = pageIndex()
            nb.pages[i].strokes.append(Fixtures.randomStroke(&rng))
        case .eraseStroke:
            let i = pageIndex()
            guard !nb.pages[i].strokes.isEmpty else { return }
            nb.pages[i].strokes.remove(at: Int.random(in: 0..<nb.pages[i].strokes.count, using: &rng))
        case .splitStroke:
            // Tẩy từng phần: nét bị thay tại chỗ bằng các mảnh (id mới).
            let i = pageIndex()
            guard !nb.pages[i].strokes.isEmpty else { return }
            let k = Int.random(in: 0..<nb.pages[i].strokes.count, using: &rng)
            let s = nb.pages[i].strokes[k]
            let pts = s.points
            let mid = max(1, pts.count / 2)
            let a = Stroke(kind: s.kind, color: s.color, width: s.width, points: Array(pts[..<mid]), style: s.style)
            let b = Stroke(kind: s.kind, color: s.color, width: s.width, points: Array(pts[mid...]), style: s.style)
            nb.pages[i].strokes.replaceSubrange(k...k, with: [a, b])
        case .lassoMoveInPlace:
            let i = pageIndex()
            let n = nb.pages[i].strokes.count
            guard n > 0 else { return }
            let d = CGSize(width: CGFloat.random(in: -30...30, using: &rng), height: CGFloat.random(in: -30...30, using: &rng))
            for k in 0..<n where Bool.random(using: &rng) {
                nb.pages[i].strokes[k] = nb.pages[i].strokes[k].translated(by: d)
            }
        case .lassoMoveToEnd:
            let i = pageIndex()
            let n = nb.pages[i].strokes.count
            guard n > 0 else { return }
            let pick = Set((0..<n).filter { _ in Int.random(in: 0..<3, using: &rng) == 0 })
            let moved = pick.sorted().map { nb.pages[i].strokes[$0].translated(by: CGSize(width: 7, height: -3)) }
            nb.pages[i].strokes = nb.pages[i].strokes.enumerated().filter { !pick.contains($0.offset) }.map(\.element) + moved
        case .recolor:
            let i = pageIndex()
            guard !nb.pages[i].strokes.isEmpty else { return }
            let k = Int.random(in: 0..<nb.pages[i].strokes.count, using: &rng)
            nb.pages[i].strokes[k].color = RGBA.penPalette[Int.random(in: 0..<RGBA.penPalette.count, using: &rng)]
            if Bool.random(using: &rng) { nb.pages[i].strokes[k].style = PenStyle.allCases.randomElement(using: &rng)! }
        case .nudgePoints:
            let i = pageIndex()
            guard !nb.pages[i].strokes.isEmpty else { return }
            let k = Int.random(in: 0..<nb.pages[i].strokes.count, using: &rng)
            let s = nb.pages[i].strokes[k]
            nb.pages[i].strokes[k] = Stroke(id: s.id, kind: s.kind, color: s.color, width: s.width,
                                            points: s.points.map { InkPoint(x: $0.x + 1, y: $0.y, pressure: $0.pressure) },
                                            style: s.style)
        case .addText:
            let i = pageIndex()
            nb.pages[i].elements.append(text("t\(Int.random(in: 0..<1000, using: &rng))",
                                             at: CGPoint(x: CGFloat.random(in: 0...400, using: &rng), y: 30)))
        case .addImage:
            let i = pageIndex()
            nb.pages[i].elements.append(PageElement(frame: CGRect(x: 10, y: 10, width: 50, height: 40),
                                                    content: .image(asset: "img\(Int.random(in: 0..<9, using: &rng)).png")))
        case .moveElement, .resizeElement, .editText, .deleteElement:
            let i = pageIndex()
            guard !nb.pages[i].elements.isEmpty else { return }
            let k = Int.random(in: 0..<nb.pages[i].elements.count, using: &rng)
            switch op {
            case .moveElement: nb.pages[i].elements[k].frame.origin.x += 13
            case .resizeElement: nb.pages[i].elements[k].frame.size.width *= 1.5
            case .editText:
                if case .text(var tc) = nb.pages[i].elements[k].content {
                    tc.string += "!"
                    nb.pages[i].elements[k].content = .text(tc)
                }
            default: nb.pages[i].elements.remove(at: k)
            }
        case .addPage:
            var p = Fixtures.blankPage()
            if Bool.random(using: &rng) { p.strokes.append(Fixtures.randomStroke(&rng)) }
            nb.pages.insert(p, at: Int.random(in: 0...nb.pages.count, using: &rng))
        case .deletePage:
            guard nb.pages.count > 1 else { return }
            nb.pages.remove(at: pageIndex())
        case .reorderPages:
            guard nb.pages.count > 1 else { return }
            let a = pageIndex(), b = pageIndex()
            nb.pages.swapAt(a, b)
        case .pageMeta:
            let i = pageIndex()
            switch Int.random(in: 0..<3, using: &rng) {
            case 0: nb.pages[i].background = .paper(PaperStyle.allCases.randomElement(using: &rng)!)
            case 1: nb.pages[i].paperColor = Bool.random(using: &rng) ? .cream : .paperGray
            default: nb.pages[i].size = CGSize(width: 842, height: 595)
            }
        case .title:
            nb.title = "Sổ \(Int.random(in: 0..<100, using: &rng))"
        case .reorderStrokes:
            let i = pageIndex()
            if nb.pages[i].strokes.count > 1 { nb.pages[i].strokes.swapAt(0, nb.pages[i].strokes.count - 1) }
        case .noop, .reopen:
            break
        }
    }

    private func runRandomRoundTrip(seed: UInt64, steps: Int, minCompactBytes: Int?) throws -> (appends: Int, compactions: Int) {
        let dir = tempDir()
        var rng = SeededRNG(seed: seed)
        var nb = notebook(pages: 3, strokes: 4, seed: seed)
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        func makeWriter() throws -> NotebookJournalWriter {
            let w = try writer(dir, &nb)
            if let minCompactBytes { w.minCompactBytes = minCompactBytes; w.compactFraction = 0 }
            return w
        }
        var w = try makeWriter()
        var appends = 0, compactions = 0
        let ops = Op.allCases
        for step in 0..<steps {
            let op = ops[Int.random(in: 0..<ops.count, using: &rng)]
            randomEdit(&nb, &rng, op: op)
            if op == .reopen { w = try makeWriter() }
            nb.modified = Date(timeIntervalSince1970: 1_700_000_000 + Double(step))
            switch try w.save(nb, thumbnail: nil) {
            case .appended(let bytes):
                appends += 1
                if op == .addStroke { XCTAssertLessThan(bytes, 2_000, "một nét phải nhỏ (step \(step))") }
            case .compacted: compactions += 1
            case .unchanged: break
            }
            try assertSame(try NotebookIO.read(from: dir), nb, "seed \(seed) step \(step) op \(op)")
        }
        return (appends, compactions)
    }

    func testRandomEditSequenceRoundTripsAfterEverySave() throws {
        let r = try runRandomRoundTrip(seed: 42, steps: 260, minCompactBytes: nil)
        XCTAssertGreaterThan(r.appends, 150, "phần lớn lần lưu phải là ghi nối")
    }

    func testRandomEditSequenceRoundTripsWithFrequentCompaction() throws {
        let r = try runRandomRoundTrip(seed: 7, steps: 220, minCompactBytes: 6_000)
        XCTAssertGreaterThan(r.compactions, 3)
        XCTAssertGreaterThan(r.appends, 50)
    }

    // MARK: Compaction

    func testCompactionTriggersAtThresholdAndLeavesNoJournal() throws {
        let dir = tempDir()
        var nb = notebook(pages: 1, strokes: 1)
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        w.minCompactBytes = 5_000
        w.compactFraction = 0.25
        var compacted = false
        for i in 0..<60 {
            nb.pages[0].strokes.append(Fixtures.line(from: 0, to: 200, y: CGFloat(i) * 3, n: 20))
            let size = fileSize(journalURL(dir))
            let threshold = max(5_000, Int(Double(fileSize(dir.appendingPathComponent("notebook.json"))) * 0.25))
            switch try w.save(nb, thumbnail: nil) {
            case .compacted:
                compacted = true
                XCTAssertFalse(exists(journalURL(dir)), "nén xong không còn journal")
                XCTAssertGreaterThan(size, threshold / 2, "chỉ nén khi journal gần ngưỡng")
            case .appended:
                XCTAssertLessThanOrEqual(fileSize(journalURL(dir)), threshold, "journal không vượt ngưỡng")
            case .unchanged: XCTFail()
            }
            try assertSame(try NotebookIO.read(from: dir), nb)
            if compacted { break }
        }
        XCTAssertTrue(compacted)
    }

    func testDefaultThresholdIsMax256KBOr25PercentOfBase() {
        let w = NotebookJournalWriter(folder: tempDir(), persisted: nil)
        XCTAssertEqual(w.threshold(baseSize: 100_000), 256 * 1024)
        XCTAssertEqual(w.threshold(baseSize: 16_000_000), 4_000_000)
    }

    func testLegacyBaseWithoutJournalBaseCompactsOnFirstSave() throws {
        let dir = tempDir()
        var nb = notebook()
        try JSONEncoder().encode(nb).write(to: dir.appendingPathComponent("notebook.json"))
        let p = try NotebookIO.readPersisted(from: dir)
        XCTAssertNil(p.baseID)
        try assertSame(p.notebook, nb)
        let w = NotebookJournalWriter(folder: dir, persisted: p)
        nb.pages[0].strokes.append(Fixtures.line(from: 0, to: 9, y: 9))
        guard case .compacted = try w.save(nb, thumbnail: nil) else { return XCTFail("sổ cũ: lần lưu đầu phải ghi đầy đủ") }
        nb.pages[0].strokes.append(Fixtures.line(from: 0, to: 9, y: 19))
        guard case .appended = try w.save(nb, thumbnail: nil) else { return XCTFail("sau đó ghi nối") }
        try assertSame(try NotebookIO.read(from: dir), nb)
    }

    func testWriterWithoutStateCompactsFirst() throws {
        let dir = tempDir()
        var nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = NotebookJournalWriter(folder: dir, persisted: nil)
        nb.title = "x"
        guard case .compacted = try w.save(nb, thumbnail: nil) else { return XCTFail() }
        nb.title = "y"
        guard case .appended = try w.save(nb, thumbnail: nil) else { return XCTFail() }
        XCTAssertEqual(try NotebookIO.read(from: dir).title, "y")
    }

    func testBaseRewrittenBehindWritersBackForcesCompaction() throws {
        let dir = tempDir()
        var nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        nb.title = "a"
        _ = try w.save(nb, thumbnail: nil)
        // Ai đó ghi đầy đủ (vd. đổi tên) sau lưng writer: journal mất, base mới.
        var other = nb
        other.title = "khác"
        try NotebookIO.write(other, to: dir, thumbnail: nil)
        nb.pages[0].strokes.append(Fixtures.line(from: 0, to: 9, y: 9))
        guard case .compacted = try w.save(nb, thumbnail: nil) else { return XCTFail("phải ghi đầy đủ, không nối vào base lạ") }
        try assertSame(try NotebookIO.read(from: dir), nb)
    }

    func testCreatedOrIDOrLegacyCameraChangeForcesCompaction() throws {
        let dir = tempDir()
        var nb = notebook()
        nb.boardCamera = Camera(offset: .zero, zoom: 2)
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        nb.boardCamera = nil
        guard case .compacted = try w.save(nb, thumbnail: nil) else { return XCTFail() }
        XCTAssertNil(try NotebookIO.read(from: dir).boardCamera)
        nb.created = Date(timeIntervalSince1970: 5)
        guard case .compacted = try w.save(nb, thumbnail: nil) else { return XCTFail() }
        XCTAssertEqual(try NotebookIO.read(from: dir).created, nb.created)
    }

    // MARK: Torn tail / stale / garbage

    /// base + 3 lần lưu; trả về (dir, các trạng thái sau mỗi lần lưu, độ dài journal sau mỗi lần lưu).
    private func threeSaves() throws -> (URL, [Notebook], [Int]) {
        let dir = tempDir()
        var nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        var states: [Notebook] = [], sizes: [Int] = []
        for i in 0..<3 {
            nb.pages[i % 2].strokes.append(Fixtures.line(from: 0, to: 50, y: CGFloat(i) * 10))
            nb.title = "s\(i)"
            guard case .appended = try w.save(nb, thumbnail: nil) else { XCTFail(); break }
            states.append(nb)
            sizes.append(fileSize(journalURL(dir)))
        }
        return (dir, states, sizes)
    }

    func testTornTailKeepsEarlierRecords() throws {
        let (dir, states, sizes) = try threeSaves()
        let h = try FileHandle(forWritingTo: journalURL(dir))
        try h.truncate(atOffset: UInt64(sizes[1] + (sizes[2] - sizes[1]) / 2))
        try h.close()
        let p = try NotebookIO.readPersisted(from: dir)
        try assertSame(p.notebook, states[1])
        XCTAssertEqual(p.journalLength, sizes[1])
    }

    func testTruncatedFrameHeaderIgnored() throws {
        let (dir, states, sizes) = try threeSaves()
        let h = try FileHandle(forWritingTo: journalURL(dir))
        try h.truncate(atOffset: UInt64(sizes[1] + 3))
        try h.close()
        try assertSame(try NotebookIO.read(from: dir), states[1])
    }

    func testGarbageCRCStopsReplayAtThatRecord() throws {
        let (dir, states, sizes) = try threeSaves()
        var data = try Data(contentsOf: journalURL(dir))
        data[sizes[1] + 8 + 5] ^= 0xFF          // sửa một byte payload của bản ghi thứ 3
        try data.write(to: journalURL(dir))
        try assertSame(try NotebookIO.read(from: dir), states[1])
        // Hỏng bản ghi giữa → các bản ghi sau cũng bị bỏ.
        data[sizes[0] + 8 + 5] ^= 0xFF
        try data.write(to: journalURL(dir))
        try assertSame(try NotebookIO.read(from: dir), states[0])
    }

    func testUndecodablePayloadWithValidCRCStopsReplay() throws {
        let (dir, states, sizes) = try threeSaves()
        var data = try Data(contentsOf: journalURL(dir)).prefix(sizes[1])
        let junk = Data("{\"nope\":1}".utf8)
        data.append(NotebookJournal.frame(junk))
        try data.write(to: journalURL(dir))
        try assertSame(try NotebookIO.read(from: dir), states[1])
    }

    func testNextAppendTruncatesTornGarbageFromReopenedState() throws {
        let (dir, states, sizes) = try threeSaves()
        let h = try FileHandle(forWritingTo: journalURL(dir))
        try h.truncate(atOffset: UInt64(sizes[2] - 4))
        try h.close()
        var nb = states[1]
        let w = try writer(dir, &nb)
        nb.title = "tiếp"
        guard case .appended(let bytes) = try w.save(nb, thumbnail: nil) else { return XCTFail() }
        XCTAssertEqual(fileSize(journalURL(dir)), sizes[1] + bytes, "rác cuối file bị cắt trước khi nối")
        try assertSame(try NotebookIO.read(from: dir), nb)
    }

    func testNextAppendTruncatesGarbageLeftByFailedWrite() throws {
        let dir = tempDir()
        var nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        nb.title = "1"
        _ = try w.save(nb, thumbnail: nil)
        let good = fileSize(journalURL(dir))
        // Lần ghi trước bị đứt giữa chừng: còn rác sau offset tốt cuối cùng của writer.
        let h = try FileHandle(forWritingTo: journalURL(dir))
        try h.seekToEnd()
        try h.write(contentsOf: Data([0x40, 0, 0, 0, 1, 2, 3, 4, 5, 6]))
        try h.close()
        nb.title = "2"
        guard case .appended(let bytes) = try w.save(nb, thumbnail: nil) else { return XCTFail() }
        XCTAssertEqual(fileSize(journalURL(dir)), good + bytes)
        try assertSame(try NotebookIO.read(from: dir), nb)
    }

    func testStaleJournalFromOlderBaseIgnored() throws {
        let dir = tempDir()
        var nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        nb.title = "trong journal"
        _ = try w.save(nb, thumbnail: nil)
        let stale = try Data(contentsOf: journalURL(dir))
        // Crash giữa "ghi base mới" và "xoá journal": base mới + journal cũ.
        var fresh = nb
        fresh.title = "base mới"
        try NotebookIO.write(fresh, to: dir, thumbnail: nil)
        try stale.write(to: journalURL(dir))
        let p = try NotebookIO.readPersisted(from: dir)
        XCTAssertEqual(p.notebook.title, "base mới")
        XCTAssertEqual(p.journalLength, 0)
        // Lần nối sau ghi đè journal cũ bằng header của base mới.
        fresh.title = "nối"
        guard case .appended = try NotebookJournalWriter(folder: dir, persisted: p).save(fresh, thumbnail: nil) else { return XCTFail() }
        XCTAssertEqual(try NotebookIO.read(from: dir).title, "nối")
    }

    func testGarbageOrMissingHeaderIgnored() throws {
        let dir = tempDir()
        let nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        for junk in [Data(), Data("IN".utf8), Data("XXXX\u{1}0123456789abcdefgh".utf8), Data(repeating: 0, count: 200)] {
            try junk.write(to: journalURL(dir))
            let p = try NotebookIO.readPersisted(from: dir)
            try assertSame(p.notebook, nb)
            XCTAssertEqual(p.journalLength, 0)
        }
        // Header đúng nhưng phiên bản lạ.
        var h = try XCTUnwrap(NotebookJournal.header(base: NotebookIO.readPersisted(from: dir).baseID!))
        h[4] = 99
        try h.write(to: journalURL(dir))
        XCTAssertEqual(try NotebookIO.readPersisted(from: dir).journalLength, 0)
    }

    func testLegacyNotebookWithoutJournalLoads() throws {
        let dir = tempDir()
        let nb = notebook()
        try JSONEncoder().encode(nb).write(to: dir.appendingPathComponent("notebook.json"))
        try assertSame(try NotebookIO.read(from: dir), nb)
    }

    func testCRC32KnownValue() {
        XCTAssertEqual(NotebookJournal.crc32(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(NotebookJournal.crc32(Data()), 0)
    }

    // MARK: Read errors / corruption that is not a torn tail

    private func recoveredCopies(_ dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(NotebookJournal.fileName + ".recovered-") }
    }

    func testUnreadableJournalFailsOpenAndLeavesJournalUntouched() throws {
        let (lib, id, nb) = try libraryWithPendingJournal()
        let url = journalURL(lib.folder(for: id))
        let original = try Data(contentsOf: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        XCTAssertThrowsError(try NotebookIO.readPersisted(from: lib.folder(for: id)), "lỗi đọc ≠ không có journal")
        XCTAssertThrowsError(try NotebookEditor(id: id, library: lib), "mở sổ phải thất bại, không ghi gì")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        XCTAssertEqual(try Data(contentsOf: url), original)
        try assertSame(try NotebookIO.read(from: lib.folder(for: id)), nb)
    }

    func testMissingJournalIsNotAnError() throws {
        let dir = tempDir()
        var nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let p = try NotebookIO.readPersisted(from: dir)
        XCTAssertEqual(p.journalLength, 0)
        XCTAssertFalse(p.journalNeedsRecovery)
        _ = try writer(dir, &nb)
    }

    /// threeSaves rồi thay bản ghi thứ 2 bằng một frame CRC hợp lệ không áp được (trang lạ trong `order`).
    private func journalWithUnapplicableMiddleRecord() throws -> (URL, [Notebook], Data) {
        let (dir, states, sizes) = try threeSaves()
        let data = try Data(contentsOf: journalURL(dir))
        let bad = JournalRecord(modified: Date(), order: [UUID()])
        var crafted = data.prefix(sizes[0])
        crafted.append(NotebookJournal.frame(try JSONEncoder().encode(bad)))
        crafted.append(data[sizes[1]..<sizes[2]])
        try crafted.write(to: journalURL(dir))
        return (dir, states, crafted)
    }

    func testUnapplicableRecordIsPreservedBeforeNextSave() throws {
        let (dir, states, original) = try journalWithUnapplicableMiddleRecord()
        let p = try NotebookIO.readPersisted(from: dir)
        try assertSame(p.notebook, states[0])
        XCTAssertTrue(p.journalNeedsRecovery)
        XCTAssertTrue(recoveredCopies(dir).isEmpty, "chỉ đọc thì không chép gì")
        var nb = p.notebook
        let w = NotebookJournalWriter(folder: dir, persisted: p)
        nb.title = "sau khi hỏng"
        guard case .compacted = try w.save(nb, thumbnail: nil) else { return XCTFail("phải ghi đầy đủ sau khi giữ bản sao") }
        let copies = recoveredCopies(dir)
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try copies.first.map { try Data(contentsOf: $0) }, original, "bản sao giữ nguyên byte gốc")
        try assertSame(try NotebookIO.read(from: dir), nb)
        // Lần lưu sau: ghi nối bình thường, không chép thêm.
        nb.title = "tiếp"
        guard case .appended = try w.save(nb, thumbnail: nil) else { return XCTFail() }
        XCTAssertEqual(recoveredCopies(dir).count, 1)
    }

    func testMidFileCRCMismatchIsPreservedBeforeNextSave() throws {
        let (dir, states, sizes) = try threeSaves()
        var data = try Data(contentsOf: journalURL(dir))
        data[sizes[0] + 8 + 5] ^= 0xFF          // bản ghi 2 hỏng, bản ghi 3 phía sau còn nguyên
        try data.write(to: journalURL(dir))
        var nb = states[0]
        let w = try writer(dir, &nb)
        nb.title = "x"
        guard case .compacted = try w.save(nb, thumbnail: nil) else { return XCTFail() }
        XCTAssertEqual(try recoveredCopies(dir).first.map { try Data(contentsOf: $0) }, data)
        try assertSame(try NotebookIO.read(from: dir), nb)
    }

    func testTornTailIsNotPreserved() throws {
        // Frame cuối cụt tới EOF, và frame cuối sai CRC kết thúc đúng EOF: cả hai là ghi đứt → cắt bỏ, không chép.
        for corruptFinalCRC in [false, true] {
            let (dir, states, sizes) = try threeSaves()
            if corruptFinalCRC {
                var data = try Data(contentsOf: journalURL(dir))
                data[sizes[1] + 8 + 5] ^= 0xFF
                try data.write(to: journalURL(dir))
            } else {
                let h = try FileHandle(forWritingTo: journalURL(dir))
                try h.truncate(atOffset: UInt64(sizes[2] - 7))
                try h.close()
            }
            let p = try NotebookIO.readPersisted(from: dir)
            XCTAssertFalse(p.journalNeedsRecovery)
            var nb = states[1]
            let w = try writer(dir, &nb)
            nb.title = "y"
            guard case .appended = try w.save(nb, thumbnail: nil) else { return XCTFail() }
            XCTAssertTrue(recoveredCopies(dir).isEmpty)
            try assertSame(try NotebookIO.read(from: dir), nb)
        }
    }

    func testUnknownJournalVersionIsPreservedBeforeNextSave() throws {
        let (dir, _, _) = try threeSaves()
        var data = try Data(contentsOf: journalURL(dir))
        data[4] = 2                             // bản app mới hơn?
        try data.write(to: journalURL(dir))
        var nb = try NotebookIO.read(from: dir)
        XCTAssertTrue(try NotebookIO.readPersisted(from: dir).journalNeedsRecovery)
        let w = try writer(dir, &nb)
        nb.title = "z"
        _ = try w.save(nb, thumbnail: nil)
        XCTAssertEqual(try recoveredCopies(dir).first.map { try Data(contentsOf: $0) }, data)
    }

    func testRenamePreservesCorruptJournal() async throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "A", style: .lined, size: .a4Portrait, paperColor: .white)
        let dir = lib.folder(for: id)
        let junk = NotebookJournal.header(base: try XCTUnwrap(NotebookIO.readPersisted(from: dir).baseID))
            + NotebookJournal.frame(Data("{\"nope\":1}".utf8)) + Data(repeating: 7, count: 40)
        try junk.write(to: journalURL(dir))
        await lib.rename(id, to: "B")
        XCTAssertEqual(try NotebookIO.read(from: dir).title, "B")
        XCTAssertEqual(try recoveredCopies(dir).first.map { try Data(contentsOf: $0) }, junk)
    }

    func testEditorPreservesCorruptJournalOnFirstSave() throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "A", style: .lined, size: .a4Portrait, paperColor: .white)
        let dir = lib.folder(for: id)
        let junk = NotebookJournal.header(base: try XCTUnwrap(NotebookIO.readPersisted(from: dir).baseID))
            + NotebookJournal.frame(Data("{\"nope\":1}".utf8)) + NotebookJournal.frame(Data("{}".utf8))
        try junk.write(to: journalURL(dir))
        let ed = try NotebookEditor(id: id, library: lib)
        ed.addStroke(Fixtures.line(from: 0, to: 9, y: 9), to: ed.notebook.pages[0].id)
        XCTAssertTrue(ed.close())
        XCTAssertEqual(try recoveredCopies(dir).first.map { try Data(contentsOf: $0) }, junk)
        XCTAssertEqual(try NotebookIO.read(from: dir).pages[0].strokes.count, 1)
    }

    func testAppendRefusesToExtendShortOrMissingJournal() throws {
        let dir = tempDir()
        let w = NotebookJournalWriter(folder: dir, persisted: nil)
        XCTAssertThrowsError(try w.append(Data([1, 2, 3]), at: 100), "không tạo file mới ở offset > 0")
        XCTAssertFalse(exists(journalURL(dir)))
        try Data(repeating: 1, count: 10).write(to: journalURL(dir))
        XCTAssertThrowsError(try w.append(Data([1, 2, 3]), at: 100), "không kéo dài file bằng số 0")
        XCTAssertEqual(fileSize(journalURL(dir)), 10)
    }

    func testShortJournalBehindWritersBackForcesCompaction() throws {
        let dir = tempDir()
        var nb = notebook()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let w = try writer(dir, &nb)
        nb.title = "1"
        _ = try w.save(nb, thumbnail: nil)
        try FileManager.default.removeItem(at: journalURL(dir))
        nb.title = "2"
        guard case .compacted = try w.save(nb, thumbnail: nil) else { return XCTFail() }
        XCTAssertEqual(try NotebookIO.read(from: dir).title, "2")
    }

    // MARK: Library operations

    private func libraryWithPendingJournal() throws -> (LibraryStore, UUID, Notebook) {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "Gốc", style: .lined, size: .a4Portrait, paperColor: .white)
        let dir = lib.folder(for: id)
        var nb = try NotebookIO.read(from: dir)
        let w = try writer(dir, &nb)
        nb.pages[0].strokes.append(Fixtures.line(from: 0, to: 80, y: 20))
        nb.pages.append(Fixtures.blankPage())
        guard case .appended = try w.save(nb, thumbnail: nil) else { XCTFail(); return (lib, id, nb) }
        return (lib, id, nb)
    }

    func testRenameKeepsPendingJournalContent() async throws {
        let (lib, id, nb) = try libraryWithPendingJournal()
        await lib.rename(id, to: "Mới")
        let back = try NotebookIO.read(from: lib.folder(for: id))
        XCTAssertEqual(back.title, "Mới")
        XCTAssertEqual(back.pages.count, 2)
        XCTAssertEqual(back.pages[0].strokes.map(\.id), nb.pages[0].strokes.map(\.id))
        XCTAssertFalse(exists(journalURL(lib.folder(for: id))), "đổi tên = ghi đầy đủ")
        XCTAssertEqual(try NotebookIO.readMeta(from: lib.folder(for: id)).title, "Mới")
    }

    func testDuplicateKeepsPendingJournalContent() async throws {
        let (lib, id, nb) = try libraryWithPendingJournal()
        let ok = await lib.duplicate(id)
        XCTAssertTrue(ok)
        let copyID = try XCTUnwrap(lib.notebooks.first { $0.id != id }?.id)
        let back = try lib.load(copyID)
        XCTAssertEqual(back.pages.count, 2)
        XCTAssertEqual(back.pages[0].strokes.map(\.id), nb.pages[0].strokes.map(\.id))
        XCTAssertEqual(try lib.load(id).pages.count, 2, "bản gốc vẫn còn nội dung journal")
    }

    func testLibraryLoadAndFallbackListingSeeJournal() throws {
        let (lib, id, _) = try libraryWithPendingJournal()
        XCTAssertEqual(try lib.load(id).pages.count, 2)
        try FileManager.default.removeItem(at: lib.folder(for: id).appendingPathComponent("meta.json"))
        lib.reload()
        XCTAssertEqual(lib.notebooks.first { $0.id == id }?.pageCount, 2)
    }

    // MARK: Editor integration

    func testEditorSaveAppendsAndCloseBelowThresholdDoesNotCompact() throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "E", style: .lined, size: .a4Portrait, paperColor: .white)
        let dir = lib.folder(for: id)
        let baseBefore = try Data(contentsOf: dir.appendingPathComponent("notebook.json"))
        let thumbBefore = try Data(contentsOf: dir.appendingPathComponent("thumb.png"))
        let ed = try NotebookEditor(id: id, library: lib)
        let pid = ed.notebook.pages[0].id
        ed.addStroke(Fixtures.line(from: 0, to: 300, y: 100), to: pid)
        ed.saveNow(sync: true)
        XCTAssertFalse(ed.isDirty)
        XCTAssertEqual(ed.saveStatus.state, .saved)
        XCTAssertTrue(exists(journalURL(dir)))
        XCTAssertNotEqual(try Data(contentsOf: dir.appendingPathComponent("thumb.png")), thumbBefore, "thumb vẫn được vẽ lại")
        ed.notebook.title = "Tên mới"
        ed.addStroke(Fixtures.line(from: 0, to: 300, y: 200), to: pid)
        XCTAssertTrue(ed.close())
        XCTAssertTrue(exists(journalURL(dir)), "đóng sổ không ép nén")
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("notebook.json")), baseBefore)
        let meta = try NotebookIO.readMeta(from: dir)
        XCTAssertEqual(meta.title, "Tên mới")
        XCTAssertEqual(meta.modified, ed.notebook.modified)
        let ed2 = try NotebookEditor(id: id, library: lib)
        XCTAssertEqual(ed2.notebook.title, "Tên mới")
        XCTAssertEqual(ed2.notebook.pages[0].strokes.map(\.id), ed.notebook.pages[0].strokes.map(\.id))
        // Mở lại rồi lưu tiếp vẫn nối vào journal cũ.
        let before = fileSize(journalURL(dir))
        ed2.addStroke(Fixtures.line(from: 0, to: 300, y: 300), to: pid)
        ed2.saveNow(sync: true)
        XCTAssertGreaterThan(fileSize(journalURL(dir)), before)
        XCTAssertEqual(try NotebookIO.read(from: dir).pages[0].strokes.count, 3)
        ed2.close()
    }

    func testEditorAsyncSavesStayOrderedThroughJournal() async throws {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "E", style: .lined, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        ed.beforeWriteHook = { usleep(20_000) }
        let pid = ed.notebook.pages[0].id
        for i in 0..<5 {
            ed.addStroke(Fixtures.line(from: 0, to: 50, y: CGFloat(i) * 10), to: pid)
            ed.saveNow()
        }
        XCTAssertTrue(ed.flushAll())
        let back = try NotebookIO.read(from: lib.folder(for: id))
        XCTAssertEqual(back.pages[0].strokes.map(\.id), ed.notebook.pages[0].strokes.map(\.id))
        ed.close()
    }

    // MARK: Benchmark

    func testJournalBenchmark50kStrokeBoard() throws {
        let root = tempDir("bench")
        let id = try SampleLibrary.generatePanBenchBoard(at: root, strokes: 50_000, photos: 0)
        let dir = root.appendingPathComponent(id.uuidString, isDirectory: true)
        var nb = try NotebookIO.read(from: dir)
        XCTAssertEqual(nb.pages[0].strokes.count, 50_000)

        let t0 = Date()
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let fullMS = Date().timeIntervalSince(t0) * 1000
        let fullBytes = fileSize(dir.appendingPathComponent("notebook.json"))

        let w = try writer(dir, &nb)
        nb.pages[0].strokes.append(Fixtures.line(from: 0, to: 300, y: 100, n: 40))
        nb.modified = Date()
        let t1 = Date()
        let r = try w.save(nb, thumbnail: nil)
        let journalMS = Date().timeIntervalSince(t1) * 1000
        guard case .appended(let journalBytes) = r else { return XCTFail("phải ghi nối: \(r)") }
        XCTAssertLessThan(journalBytes, 4_000)
        XCTAssertEqual(try NotebookIO.read(from: dir).pages[0].strokes.count, 50_001)

        // Mở sổ khi journal gần ngưỡng: base mới + 2000 bản ghi một nét (dựng thẳng, không qua diff cho nhanh).
        try NotebookIO.write(nb, to: dir, thumbnail: nil)
        let t2 = Date()
        let bare = try NotebookIO.readPersisted(from: dir)
        let openBaseMS = Date().timeIntervalSince(t2) * 1000
        let pid = nb.pages[0].id
        var journal = NotebookJournal.header(base: try XCTUnwrap(bare.baseID))
        let enc = JSONEncoder()
        for k in 0..<2000 {
            let s = Fixtures.line(from: 0, to: 300, y: CGFloat(k), n: 40)
            let rec = JournalRecord(modified: Date(), deltas: [PageDelta(page: pid, strokes: [.init(i: 50_001 + k, s: s)])])
            journal.append(NotebookJournal.frame(try enc.encode(rec)))
        }
        try journal.write(to: journalURL(dir))
        let t3 = Date()
        let opened = try NotebookIO.readPersisted(from: dir)
        let openJournalMS = Date().timeIntervalSince(t3) * 1000
        XCTAssertEqual(opened.notebook.pages[0].strokes.count, 52_001)
        XCTAssertEqual(opened.journalLength, journal.count)
        print(String(format: "JOURNAL-BENCH strokes=50000 full: %d bytes %.1f ms | journal (+1 stroke): %d bytes %.1f ms"
                     + " | open base: %.1f ms | open +2000 records (%d bytes): %.1f ms",
                     fullBytes, fullMS, journalBytes, journalMS, openBaseMS, journal.count, openJournalMS))
    }
}
