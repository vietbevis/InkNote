import XCTest
@testable import InkNoteCore

@MainActor
final class PenSettingsTests: XCTestCase {
    private var suites: [String] = []
    private var tmp: [URL] = []

    override func tearDown() {
        for s in suites { UserDefaults().removePersistentDomain(forName: s) }
        for u in tmp { try? FileManager.default.removeItem(at: u) }
        suites = []; tmp = []
        super.tearDown()
    }

    private func makeStore() -> PenSettingsStore {
        let name = "inknote.test.\(UUID().uuidString)"
        suites.append(name)
        return PenSettingsStore(defaults: UserDefaults(suiteName: name)!)
    }

    private func makeEditor(_ store: PenSettingsStore) throws -> NotebookEditor {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pensettings-\(UUID().uuidString)")
        tmp.append(root)
        let lib = LibraryStore(root: root, moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        return try NotebookEditor(id: id, library: lib, penSettings: store)
    }

    func testStoreRoundTripsPenAndHighlighter() {
        let s = makeStore()
        XCTAssertNil(s.pen); XCTAssertNil(s.highlighter)
        s.pen = (RGBA(0.1, 0.2, 0.3), 3.2, .fountain)
        s.highlighter = (RGBA(1, 0.9, 0.2, 0.4), 22)
        let s2 = PenSettingsStore(defaults: s.defaults)
        XCTAssertEqual(s2.pen?.color, RGBA(0.1, 0.2, 0.3))
        XCTAssertEqual(s2.pen?.width, 3.2)
        XCTAssertEqual(s2.pen?.style, .fountain)
        XCTAssertEqual(s2.highlighter?.color, RGBA(1, 0.9, 0.2, 0.4))
        XCTAssertEqual(s2.highlighter?.width, 22)
    }

    func testNewEditorLoadsSavedPen() throws {
        let s = makeStore()
        s.pen = (RGBA(0.5, 0.1, 0.1), 5, .dashed)
        s.highlighter = (RGBA(0.2, 0.9, 0.2, 0.4), 8)
        let ed = try makeEditor(s)
        XCTAssertEqual(ed.penColor, RGBA(0.5, 0.1, 0.1))
        XCTAssertEqual(ed.penWidth, 5)
        XCTAssertEqual(ed.penStyle, .dashed)
        XCTAssertEqual(ed.highlighterColor, RGBA(0.2, 0.9, 0.2, 0.4))
        XCTAssertEqual(ed.highlighterWidth, 8)
    }

    func testEditorWithEmptyStoreKeepsDefaults() throws {
        let ed = try makeEditor(makeStore())
        XCTAssertEqual(ed.penStyle, .ballpoint)
        XCTAssertEqual(ed.penWidth, 2.0)
    }

    func testEditorChangeIsSavedAndSeenByNextEditor() throws {
        let s = makeStore()
        let a = try makeEditor(s)
        a.penStyle = .pencil
        a.penColor = RGBA(0.9, 0.2, 0.2)
        a.penWidth = 5
        a.highlighterColor = RGBA(0.3, 0.3, 0.9, 0.4)
        a.highlighterWidth = 22
        let b = try makeEditor(s)
        XCTAssertEqual(b.penColor, RGBA(0.9, 0.2, 0.2))
        XCTAssertEqual(b.penWidth, 5)
        XCTAssertEqual(b.penStyle, .pencil)
        XCTAssertEqual(b.highlighterColor, RGBA(0.3, 0.3, 0.9, 0.4))
        XCTAssertEqual(b.highlighterWidth, 22)
    }

    func testSectionsForPenAndShape() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .pen, hasSelection: false), [.colors, .widths, .pressure, .stabilizer])
        XCTAssertEqual(ToolOptionsModel.sections(for: .highlighter, hasSelection: false), [.colors, .widths, .straighten, .stabilizer])
        XCTAssertEqual(ToolOptionsModel.sections(for: .shape, hasSelection: false), [.shapeKind, .colors, .widths, .penStyle])
    }

    func testStabilizerDefaultsToThree() throws {
        XCTAssertEqual(try makeEditor(makeStore()).stabilizerLevel, 3)
    }

    func testStabilizerLevelPersistsToNextEditor() throws {
        let s = makeStore()
        let a = try makeEditor(s)
        a.stabilizerLevel = 7
        XCTAssertEqual(s.stabilizerLevel, 7)
        XCTAssertEqual(try makeEditor(s).stabilizerLevel, 7)
    }

    func testStabilizerLevelIsClamped() throws {
        let s = makeStore()
        let ed = try makeEditor(s)
        ed.stabilizerLevel = 7
        ed.stabilizerLevel = 15
        XCTAssertEqual(ed.stabilizerLevel, 10)
        XCTAssertEqual(s.stabilizerLevel, 10)
        ed.stabilizerLevel = -1
        XCTAssertEqual(ed.stabilizerLevel, 0)
        XCTAssertEqual(s.stabilizerLevel, 0)
    }

    func testTestsNeverTouchStandardDefaults() throws {
        XCTAssertFalse(PenSettingsStore.shared.defaults === UserDefaults.standard)
        XCTAssertFalse(makeStore().defaults === UserDefaults.standard)
        // Editor dựng bằng store mặc định (như hầu hết test khác) cũng không được ghi vào .standard.
        let before = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("inknote.pen.") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pensettings-\(UUID().uuidString)")
        tmp.append(root)
        let lib = LibraryStore(root: root, moveToTrash: false)
        let ed = try NotebookEditor(id: try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white), library: lib)
        ed.penWidth = 7.77
        let after = UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("inknote.pen.") }
        XCTAssertEqual(Set(before), Set(after))
    }

    func testStaleEditorDoesNotClobberNewerFields() throws {
        let s = makeStore()
        let a = try makeEditor(s)
        let b = try makeEditor(s)   // tạo trước khi A đổi màu
        a.penColor = RGBA(0.9, 0.1, 0.1)
        b.penWidth = 5
        XCTAssertEqual(s.pen(for: .ballpoint)?.color, RGBA(0.9, 0.1, 0.1))
        XCTAssertEqual(s.pen(for: .ballpoint)?.width, 5)
        a.highlighterColor = RGBA(0.2, 0.2, 0.9, 0.4)
        b.highlighterWidth = 22
        XCTAssertEqual(s.highlighter?.color, RGBA(0.2, 0.2, 0.9, 0.4))
        XCTAssertEqual(s.highlighter?.width, 22)
    }

    func testIsolationSelectionFromEnvironment() {
        XCTAssertFalse(PenSettingsStore.shouldIsolate(environment: [:], xctestLoaded: false))
        XCTAssertFalse(PenSettingsStore.shouldIsolate(environment: ["INKNOTE_SNAPSHOT_DIR": ""], xctestLoaded: false))
        XCTAssertTrue(PenSettingsStore.shouldIsolate(environment: ["INKNOTE_SNAPSHOT_DIR": "/x"], xctestLoaded: false))
        XCTAssertTrue(PenSettingsStore.shouldIsolate(environment: ["INKNOTE_OVERLAY_PROBE": "/o.json"], xctestLoaded: false))
        XCTAssertTrue(PenSettingsStore.shouldIsolate(environment: ["XCTestConfigurationFilePath": "/y"], xctestLoaded: false))
        XCTAssertTrue(PenSettingsStore.shouldIsolate(environment: [:], xctestLoaded: true))
    }

    func testRecentColorsCapDedupOrder() {
        let s = makeStore()
        for i in 0..<10 { s.noteRecentColor(RGBA(Double(i) / 10, 0, 0)) }
        XCTAssertEqual(s.recentColors.count, 8)
        XCTAssertEqual(s.recentColors.first, RGBA(0.9, 0, 0))
        s.noteRecentColor(RGBA(0.5, 0, 0, 0.3))
        XCTAssertEqual(s.recentColors.first, RGBA(0.5, 0, 0))
        XCTAssertEqual(s.recentColors.count, 8)
        XCTAssertEqual(s.recentColors.filter { $0 == RGBA(0.5, 0, 0) }.count, 1)
        XCTAssertEqual(PenSettingsStore(defaults: s.defaults).recentColors, s.recentColors)
    }

    func testHexParseAndFormat() {
        let a = RGBA(hex: "#1a2B3c")
        XCTAssertEqual(a?.hex, "#1A2B3C")
        XCTAssertEqual(RGBA(hex: "1A2B3C")?.hex, "#1A2B3C")
        XCTAssertEqual(a?.a, 1)
        XCTAssertNil(RGBA(hex: "#12345"))
        XCTAssertNil(RGBA(hex: "GGGGGG"))
        XCTAssertNil(RGBA(hex: ""))
    }

    func testHSBRoundTrip() {
        for c in [RGBA(1, 0, 0), RGBA(0.2, 0.6, 0.9), RGBA(0.5, 0.5, 0.5), RGBA(0, 0, 0), RGBA(1, 1, 1), RGBA(0.86, 0.2, 0.2)] {
            let (h, s, b) = c.hsb
            let d = RGBA(hue: h, saturation: s, brightness: b)
            XCTAssertEqual(d.r, c.r, accuracy: 1.0 / 255)
            XCTAssertEqual(d.g, c.g, accuracy: 1.0 / 255)
            XCTAssertEqual(d.b, c.b, accuracy: 1.0 / 255)
        }
    }

    func testHexRoundTripIsExactAndQuantizedMatchesHex() {
        for v in stride(from: 0, to: 0x1000000, by: 0x10F1F) {
            let hex = String(format: "#%06X", v)
            let c = RGBA(hex: hex)!
            XCTAssertEqual(RGBA(hex: c.hex), c)
            let (h, s, b) = c.hsb
            let drag = RGBA(hue: h, saturation: s, brightness: b)
            XCTAssertEqual(drag.quantized, c.quantized, hex)
        }
    }

    func testRecentsNeverHoldSameHexTwice() {
        let s = makeStore()
        let c = RGBA(hex: "#3366CC")!
        s.noteRecentColor(c)
        s.noteRecentColor(RGBA(c.r + 1e-9, c.g, c.b))
        XCTAssertEqual(s.recentColors.count, 1)
    }

    func testPerPenRecordsAreIndependent() {
        let s = makeStore()
        let grey = RGBA(0.5, 0.5, 0.5)
        s.updatePen(.pencil, color: grey, current: (.ink, 2))
        s.updatePen(.fountain, width: 3.2, current: (.ink, 2))
        XCTAssertEqual(s.pen(for: .pencil)?.color, grey)
        XCTAssertEqual(s.pen(for: .pencil)?.width, 2)
        XCTAssertEqual(s.pen(for: .fountain)?.color, .ink)
        XCTAssertEqual(s.pen(for: .fountain)?.width, 3.2)
        XCTAssertNil(s.pen(for: .dashed))
        let again = PenSettingsStore(defaults: s.defaults)
        XCTAssertEqual(again.pen(for: .pencil)?.color, grey)
        XCTAssertEqual(again.pen(for: .fountain)?.width, 3.2)
    }

    func testShapeRecordRoundTrips() {
        let s = makeStore()
        let red = RGBA(1, 0, 0)
        s.updateShape(color: red, current: (.ink, 2, .ballpoint))
        s.updateShape(style: .dashed, current: (.ink, 2, .ballpoint))
        XCTAssertEqual(s.shape?.color, red)
        XCTAssertEqual(s.shape?.width, 2)
        XCTAssertEqual(s.shape?.style, .dashed)
    }

    func testLegacyPenMigratesToItsStyle() {
        let s = makeStore()
        let blue = RGBA(0.1, 0.2, 0.8)
        s.pen = (blue, 3.2, .fountain)
        XCTAssertEqual(s.pen(for: .fountain)?.color, blue)
        XCTAssertEqual(s.pen(for: .fountain)?.width, 3.2)
        XCTAssertNil(s.pen(for: .ballpoint))
        XCTAssertEqual(s.lastPenStyle, .fountain)
        s.updatePen(.fountain, width: 5, current: (.ink, 2))
        XCTAssertEqual(s.pen(for: .fountain)?.width, 5)
        XCTAssertEqual(s.pen(for: .fountain)?.color, blue)
    }

    func testLastPenStylePersists() {
        let s = makeStore()
        XCTAssertNil(s.lastPenStyle)
        s.lastPenStyle = .pencil
        XCTAssertEqual(PenSettingsStore(defaults: s.defaults).lastPenStyle, .pencil)
    }

    // MARK: - Mỗi bút nhớ màu/độ dày riêng

    func testEachPenRemembersColourAndWidth() throws {
        let ed = try makeEditor(makeStore())
        let blue = RGBA(0.1, 0.2, 0.8)
        let red = RGBA(0.8, 0.1, 0.1)
        ed.select(.pen(.ballpoint)); ed.penColor = red; ed.penWidth = 5
        ed.select(.pen(.fountain)); ed.penColor = blue; ed.penWidth = 3.2
        ed.select(.pen(.ballpoint))
        XCTAssertEqual(ed.penColor, red); XCTAssertEqual(ed.penWidth, 5)
        ed.select(.pen(.fountain))
        XCTAssertEqual(ed.penColor, blue); XCTAssertEqual(ed.penWidth, 3.2)
    }

    func testSwitchingPenDoesNotLeak() throws {
        let s = makeStore()
        let ed = try makeEditor(s)
        ed.select(.pen(.ballpoint))
        ed.penColor = RGBA(0, 0, 0.9); ed.penWidth = 5
        ed.select(.pen(.pencil))
        XCTAssertNil(s.pen(for: .pencil))
        XCTAssertEqual(ed.penColor, .ink)
        XCTAssertEqual(ed.penWidth, 2)
    }

    func testShapeHasOwnSettings() throws {
        let s = makeStore()
        let ed = try makeEditor(s)
        let blue = RGBA(0.1, 0.2, 0.8), red = RGBA(1, 0, 0)
        ed.penStyle = .fountain; ed.penColor = blue
        ed.tool = .shape
        XCTAssertNil(s.shape)   // chưa lưu gì: chỉ vào công cụ Hình không ghi ô
        ed.penColor = red; ed.penStyle = .dashed
        ed.tool = .pen
        XCTAssertEqual(ed.penStyle, .fountain)
        XCTAssertEqual(ed.penColor, blue)
        ed.tool = .shape
        XCTAssertEqual(ed.penColor, red)
        XCTAssertEqual(ed.penStyle, .dashed)
        XCTAssertEqual(s.lastPenStyle, .fountain)
    }

    func testSecondEditorPicksUpOtherWindowsPen() throws {
        let s = makeStore()
        let a = try makeEditor(s), b = try makeEditor(s)
        let green = RGBA(0.1, 0.7, 0.2)
        a.select(.pen(.fountain)); a.penColor = green
        b.select(.pen(.fountain))
        XCTAssertEqual(b.penColor, green)
    }

    func testNewEditorRestoresLastPen() throws {
        let s = makeStore()
        let a = try makeEditor(s)
        let grey = RGBA(0.5, 0.5, 0.5)
        a.select(.pen(.pencil)); a.penColor = grey
        let b = try makeEditor(s)
        XCTAssertEqual(b.tool, .pen)
        XCTAssertEqual(b.penStyle, .pencil)
        XCTAssertEqual(b.penColor, grey)
    }

    func testIsSelected() throws {
        let ed = try makeEditor(makeStore())
        let all = RailItem.pens + RailItem.tools
        ed.select(.pen(.dashed))
        XCTAssertEqual(all.filter { ed.isSelected($0) }, [.pen(.dashed)])
        ed.tool = .eraser
        XCTAssertEqual(all.filter { ed.isSelected($0) }, [.tool(.eraser)])
        ed.select(.highlighter)
        XCTAssertEqual(all.filter { ed.isSelected($0) }, [.highlighter])
    }

    func testSelectPenRereadsRecordChangedByAnotherWindow() throws {
        let s = makeStore()
        let a = try makeEditor(s), b = try makeEditor(s)
        a.select(.pen(.fountain)); b.select(.pen(.fountain))
        let green = RGBA(0.1, 0.8, 0.2)
        a.penColor = green
        b.select(.pen(.fountain))
        XCTAssertEqual(b.penColor, green)
        let red = RGBA(0.9, 0.1, 0.1)
        a.penColor = red
        b.select(.highlighter)
        b.select(.pen(.fountain))
        XCTAssertEqual(b.penColor, red)
    }

    func testLeavingShapeRestoresThisWindowsOwnPen() throws {
        let s = makeStore()
        let a = try makeEditor(s), b = try makeEditor(s)
        a.select(.pen(.pencil))
        b.select(.pen(.fountain))
        XCTAssertEqual(s.lastPenStyle, .fountain)
        a.select(.tool(.shape))
        a.select(.pen(.pencil))
        XCTAssertEqual(a.penStyle, .pencil)
        XCTAssertEqual(s.lastPenStyle, .fountain)
    }

    /// Rời Hình bằng phím P (`tool = .pen`) hoặc công cụ khác — không qua `select(.pen(_))` — vẫn về bút của cửa sổ này.
    func testLeavingShapeByToolChangeRestoresThisWindowsOwnPen() throws {
        let s = makeStore()
        let a = try makeEditor(s), b = try makeEditor(s)
        a.select(.pen(.pencil))
        b.select(.pen(.fountain))
        a.tool = .shape
        a.tool = .pen
        XCTAssertEqual(a.penStyle, .pencil)
        a.tool = .shape
        a.tool = .eraser
        XCTAssertEqual(a.penStyle, .pencil)
        XCTAssertEqual(s.lastPenStyle, .fountain)
    }
}
