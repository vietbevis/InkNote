import XCTest
@testable import InkNoteCore

@MainActor
final class AppSettingsStoreTests: XCTestCase {
    private var suites: [String] = []
    private var tmp: [URL] = []

    override func tearDown() {
        for s in suites { UserDefaults().removePersistentDomain(forName: s) }
        for u in tmp { try? FileManager.default.removeItem(at: u) }
        suites = []; tmp = []
        super.tearDown()
    }

    private func makeDefaults() -> UserDefaults {
        let name = "inknote.test.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }
    private func makeSettings() -> AppSettingsStore { AppSettingsStore(defaults: makeDefaults()) }
    private func makePens() -> PenSettingsStore { PenSettingsStore(defaults: makeDefaults()) }

    private func makeEditor(_ pens: PenSettingsStore, _ app: AppSettingsStore) throws -> NotebookEditor {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("appsettings-\(UUID().uuidString)")
        tmp.append(root)
        let lib = LibraryStore(root: root, moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        return try NotebookEditor(id: id, library: lib, penSettings: pens, appSettings: app)
    }

    private let blue = RGBA(0, 0, 1, 1)
    private let red = RGBA(1, 0, 0, 1)
    private let green = RGBA(0, 1, 0, 1)

    func testBuiltInDefaultsWhenEmpty() {
        let s = makeSettings()
        XCTAssertEqual(s.defaultPen, .builtIn)
        XCTAssertEqual(s.defaultText.fontSize, 16)
        XCTAssertEqual(s.defaultText.color, .ink)
        XCTAssertFalse(s.defaultText.bold); XCTAssertFalse(s.defaultText.italic); XCTAssertFalse(s.defaultText.underline)
        XCTAssertNil(s.defaultText.highlight)
        XCTAssertEqual(s.defaultText.align, .left)
        XCTAssertFalse(s.keepRunningAfterLastWindowClosed)
        XCTAssertNil(s.libraryPath)
        XCTAssertFalse(s.openWindowAtLogin)
        XCTAssertFalse(s.overlayReadyAtLogin)
    }

    func testRoundTripAllValues() {
        let d = makeDefaults()
        let s = AppSettingsStore(defaults: d)
        let pen = DefaultPen(style: .fountain, color: blue, width: 3.2)
        let text = TextContent(string: "", fontSize: 24, color: red, bold: true, italic: true, underline: true,
                               highlight: green, align: .center)
        s.defaultPen = pen
        s.defaultText = text
        s.keepRunningAfterLastWindowClosed = true
        s.libraryPath = "/tmp/somewhere"
        s.openWindowAtLogin = true
        s.overlayReadyAtLogin = true
        let s2 = AppSettingsStore(defaults: d)
        XCTAssertEqual(s2.defaultPen, pen)
        XCTAssertEqual(s2.defaultText, text)
        XCTAssertTrue(s2.keepRunningAfterLastWindowClosed)
        XCTAssertEqual(s2.libraryPath, "/tmp/somewhere")
        XCTAssertTrue(s2.openWindowAtLogin)
        XCTAssertTrue(s2.overlayReadyAtLogin)
        s.libraryPath = nil
        XCTAssertNil(d.object(forKey: "inknote.settings.libraryPath"))
        XCTAssertNil(AppSettingsStore(defaults: d).libraryPath)
    }

    func testDefaultTextIsStoredWithoutContentRunsOrFill() throws {
        let d = makeDefaults()
        let s = AppSettingsStore(defaults: d)
        s.defaultText = TextContent(string: "hello", fontSize: 20, color: red,
                                    runs: [TextRun(length: 5, style: TextStyle(fontSize: 30, color: red))], fill: green)
        let back = try XCTUnwrap(AppSettingsStore(defaults: d).defaultText as TextContent?)
        XCTAssertEqual(back.string, "")
        XCTAssertNil(back.runs)
        XCTAssertNil(back.fill)
        XCTAssertEqual(back.fontSize, 20)
    }

    func testCorruptValueFallsBackToBuiltIn() {
        let d = makeDefaults()
        d.set(Data("x".utf8), forKey: "inknote.settings.defaultPen")
        d.set(Data("x".utf8), forKey: "inknote.settings.defaultText")
        let s = AppSettingsStore(defaults: d)
        XCTAssertEqual(s.defaultPen, .builtIn)
        XCTAssertEqual(s.defaultText, AppSettingsStore.builtInText)
    }

    func testSharedIsIsolatedUnderXCTest() {
        let shared = AppSettingsStore.shared
        XCTAssertFalse(shared.defaults === UserDefaults.standard)
        let old = shared.keepRunningAfterLastWindowClosed
        shared.keepRunningAfterLastWindowClosed = true
        XCTAssertNil(UserDefaults.standard.object(forKey: "inknote.settings.keepRunning"))
        shared.keepRunningAfterLastWindowClosed = old
    }

    func testShouldIsolateCoversNewProbes() {
        XCTAssertTrue(PenSettingsStore.shouldIsolate(environment: ["INKNOTE_SETTINGS_PROBE": "/x"], xctestLoaded: false))
        XCTAssertTrue(PenSettingsStore.shouldIsolate(environment: ["INKNOTE_MENU_PROBE": "1"], xctestLoaded: false))
        XCTAssertFalse(PenSettingsStore.shouldIsolate(environment: [:], xctestLoaded: false))
    }

    private func seededPens() -> PenSettingsStore {
        let p = makePens()
        p.updatePen(.pencil, color: red, width: 5, current: (red, 5))
        p.shape = (green, 3.2, .dashed)
        p.highlighter = (RGBA(1, 0.9, 0.2, 0.4), 22)
        p.noteRecentColor(red); p.noteRecentColor(green)
        return p
    }

    func testResetPensFromDefaults() {
        let p = seededPens()
        let recents = p.recentColors
        p.resetPens(to: DefaultPen(style: .fountain, color: blue, width: 3.2))
        XCTAssertEqual(p.lastPenStyle, .fountain)
        XCTAssertEqual(p.pen(for: .fountain)?.color, blue)
        XCTAssertEqual(p.pen(for: .fountain)?.width, 3.2)
        for s in [PenStyle.pencil, .ballpoint, .dashed] {
            XCTAssertEqual(p.pen(for: s)?.color, blue, "\(s)")
            XCTAssertEqual(p.pen(for: s)?.width, 2, "\(s)")
        }
        XCTAssertEqual(p.shape?.color, blue)
        XCTAssertEqual(p.shape?.width, 3.2)
        XCTAssertEqual(p.shape?.style, .dashed)
        XCTAssertEqual(p.highlighter?.color, RGBA(1, 0.9, 0.2, 0.4))
        XCTAssertEqual(p.highlighter?.width, 22)
        XCTAssertEqual(p.recentColors, recents)
    }

    func testNewEditorStartsFromResetPen() throws {
        let p = seededPens()
        p.resetPens(to: DefaultPen(style: .fountain, color: blue, width: 3.2))
        let ed = try makeEditor(p, makeSettings())
        XCTAssertEqual(ed.penStyle, .fountain)
        XCTAssertEqual(ed.penColor, blue)
        XCTAssertEqual(ed.penWidth, 3.2)
    }

    func testReloadPenSlotPicksUpReset() throws {
        let p = makePens()
        let ed = try makeEditor(p, makeSettings())
        XCTAssertEqual(ed.penStyle, .ballpoint)
        XCTAssertEqual(ed.penColor, .ink)
        XCTAssertEqual(ed.penWidth, 2)
        p.resetPens(to: DefaultPen(style: .pencil, color: red, width: 3.2))
        ed.reloadPenSlot()
        XCTAssertEqual(ed.penStyle, .pencil)
        XCTAssertEqual(ed.penColor, red)
        XCTAssertEqual(ed.penWidth, 3.2)
        XCTAssertEqual(p.pen(for: .pencil)?.color, red)
        XCTAssertEqual(p.pen(for: .pencil)?.width, 3.2)
    }

    func testNewEditorStartsFromDefaultText() throws {
        let s = makeSettings()
        s.defaultText = TextContent(string: "", fontSize: 24, color: red, bold: true, align: .center)
        let ed = try makeEditor(makePens(), s)
        XCTAssertEqual(ed.textDefaults, s.defaultText)
        XCTAssertEqual(ed.textStyle.current.fontSize, 24)
        XCTAssertEqual(ed.textStyle.align, .center)
    }

    func testOpenEditorKeepsTextDefaultsWhenSettingsChange() throws {
        let s = makeSettings()
        let ed = try makeEditor(makePens(), s)
        s.defaultText = TextContent(string: "", fontSize: 32, color: .ink)
        XCTAssertEqual(ed.textDefaults.fontSize, 16)
    }

    func testApplyTextChange() {
        let s = makeSettings()
        s.applyTextChange(.fontSizeStep(1))
        XCTAssertEqual(s.defaultText.fontSize, 18)
        s.applyTextChange(.bold); XCTAssertTrue(s.defaultText.bold)
        s.applyTextChange(.bold); XCTAssertFalse(s.defaultText.bold)
        s.applyTextChange(.highlight(green)); XCTAssertEqual(s.defaultText.highlight, green)
        s.applyTextChange(.highlight(green)); XCTAssertNil(s.defaultText.highlight)
        s.applyTextChange(.align(.right)); XCTAssertEqual(s.defaultText.align, .right)
    }
}
