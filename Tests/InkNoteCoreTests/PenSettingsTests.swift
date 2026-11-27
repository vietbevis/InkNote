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

    func testUnknownPresetStyleKeepsOtherPresets() throws {
        let name = "inknote.test.\(UUID().uuidString)"
        suites.append(name)
        let defaults = UserDefaults(suiteName: name)!
        let store = PenSettingsStore(defaults: defaults)
        XCTAssertTrue(store.addPreset(color: RGBA(1, 0, 0, 1), width: 2, style: .pencil))
        XCTAssertTrue(store.addPreset(color: RGBA(0, 1, 0, 1), width: 3, style: .fountain))
        let data = try XCTUnwrap(defaults.data(forKey: "inknote.pen.presets"))
        var arr = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        arr[0]["style"] = "futureStyle"
        defaults.set(try JSONSerialization.data(withJSONObject: arr), forKey: "inknote.pen.presets")
        let list = store.presets
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].style, .ballpoint)
        XCTAssertEqual(list[1].style, .fountain)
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
        a.penColor = RGBA(0.9, 0.2, 0.2)
        a.penWidth = 5
        a.penStyle = .pencil
        a.highlighterColor = RGBA(0.3, 0.3, 0.9, 0.4)
        a.highlighterWidth = 22
        let b = try makeEditor(s)
        XCTAssertEqual(b.penColor, RGBA(0.9, 0.2, 0.2))
        XCTAssertEqual(b.penWidth, 5)
        XCTAssertEqual(b.penStyle, .pencil)
        XCTAssertEqual(b.highlighterColor, RGBA(0.3, 0.3, 0.9, 0.4))
        XCTAssertEqual(b.highlighterWidth, 22)
    }

    func testAddPresetDedupAndCap12() {
        let s = makeStore()
        XCTAssertTrue(s.addPreset(color: .ink, width: 2, style: .pencil))
        XCTAssertFalse(s.addPreset(color: .ink, width: 2, style: .pencil))
        XCTAssertTrue(s.addPreset(color: .ink, width: 2, style: .dashed))
        for i in 0..<10 { XCTAssertTrue(s.addPreset(color: .ink, width: CGFloat(10 + i), style: .ballpoint)) }
        XCTAssertEqual(s.presets.count, PenSettingsStore.maxPresets)
        XCTAssertFalse(s.addPreset(color: .white, width: 1, style: .ballpoint))
        XCTAssertEqual(PenSettingsStore(defaults: s.defaults).presets, s.presets)
    }

    func testRemovePreset() {
        let s = makeStore()
        s.addPreset(color: .ink, width: 1, style: .ballpoint)
        s.addPreset(color: .ink, width: 2, style: .ballpoint)
        let id = s.presets[0].id
        s.removePreset(id: id)
        XCTAssertEqual(s.presets.count, 1)
        XCTAssertEqual(s.presets[0].width, 2)
    }

    func testPresetChangeNotifies() {
        let s = makeStore()
        let exp = expectation(description: "presets")
        exp.assertForOverFulfill = false
        let tok = NotificationCenter.default.addObserver(forName: PenSettingsStore.presetsDidChange, object: s, queue: nil) { _ in exp.fulfill() }
        s.addPreset(color: .ink, width: 1, style: .ballpoint)
        wait(for: [exp], timeout: 1)
        NotificationCenter.default.removeObserver(tok)
    }

    func testApplyPresetSetsPenAndTool() throws {
        let s = makeStore()
        let ed = try makeEditor(s)
        ed.tool = .highlighter
        let p = PenPreset(id: UUID(), color: RGBA(0.1, 0.5, 0.2), width: 5, style: .fountain)
        ed.applyPreset(p)
        XCTAssertEqual(ed.penColor, p.color)
        XCTAssertEqual(ed.penWidth, 5)
        XCTAssertEqual(ed.penStyle, .fountain)
        XCTAssertEqual(ed.tool, .pen)
    }

    func testSaveCurrentPenAsPreset() throws {
        let s = makeStore()
        let ed = try makeEditor(s)
        ed.penStyle = .dashed
        XCTAssertTrue(ed.saveCurrentPenAsPreset())
        XCTAssertFalse(ed.saveCurrentPenAsPreset())
        XCTAssertEqual(s.presets.first?.style, .dashed)
    }

    func testPresetLabelVietnamese() {
        XCTAssertEqual(PenPreset(id: UUID(), color: .ink, width: 3.2, style: .fountain).label, "Bút máy · 3,2 pt")
        XCTAssertEqual(PenPreset(id: UUID(), color: .ink, width: 2, style: .ballpoint).label, "Bút bi · 2 pt")
    }

    func testSectionsForPenAndShape() {
        XCTAssertEqual(ToolOptionsModel.sections(for: .pen, hasSelection: false), [.favorites, .colors, .widths, .penStyle, .pressure])
        XCTAssertEqual(ToolOptionsModel.sections(for: .shape, hasSelection: false), [.shapeKind, .colors, .widths, .penStyle])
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
        XCTAssertEqual(s.pen?.color, RGBA(0.9, 0.1, 0.1))
        XCTAssertEqual(s.pen?.width, 5)
        a.highlighterColor = RGBA(0.2, 0.2, 0.9, 0.4)
        b.highlighterWidth = 22
        XCTAssertEqual(s.highlighter?.color, RGBA(0.2, 0.2, 0.9, 0.4))
        XCTAssertEqual(s.highlighter?.width, 22)
    }

    func testIsolationSelectionFromEnvironment() {
        XCTAssertFalse(PenSettingsStore.shouldIsolate(environment: [:], xctestLoaded: false))
        XCTAssertFalse(PenSettingsStore.shouldIsolate(environment: ["INKNOTE_SNAPSHOT_DIR": ""], xctestLoaded: false))
        XCTAssertTrue(PenSettingsStore.shouldIsolate(environment: ["INKNOTE_SNAPSHOT_DIR": "/x"], xctestLoaded: false))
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
}
