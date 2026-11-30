import XCTest
import Combine
@testable import InkNoteCore

@MainActor
final class WidthSlotTests: XCTestCase {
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
    private func makeStore() -> PenSettingsStore { PenSettingsStore(defaults: makeDefaults()) }

    private func makeEditor(_ store: PenSettingsStore) throws -> NotebookEditor {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("widthslot-\(UUID().uuidString)")
        tmp.append(root)
        let lib = LibraryStore(root: root, moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        return try NotebookEditor(id: id, library: lib, penSettings: store)
    }

    private var allSlots: [WidthSlot] { PenStyle.allCases.map { WidthSlot.pen($0) } + [.highlighter, .shape] }

    func testSlotForTool() {
        XCTAssertEqual(WidthSlot.slot(for: .pen, penStyle: .pencil), .pen(.pencil))
        XCTAssertEqual(WidthSlot.slot(for: .highlighter, penStyle: .pencil), .highlighter)
        XCTAssertEqual(WidthSlot.slot(for: .shape, penStyle: .pencil), .shape)
        for t in [Tool.eraser, .lasso, .text, .hand] { XCTAssertNil(WidthSlot.slot(for: t, penStyle: .ballpoint)) }
    }

    func testRangesAndDefaults() {
        for s in allSlots {
            XCTAssertEqual(s.range, s == .highlighter ? 4...40 : 0.5...20)
            XCTAssertEqual(s.defaultFavourites.count, 3)
            for d in s.defaultFavourites { XCTAssertTrue(s.range.contains(d), "\(s)") }
        }
        XCTAssertEqual(WidthSlot.pen(.ballpoint).defaultFavourites, [1.2, 2, 3.2])
        XCTAssertEqual(WidthSlot.pen(.fountain).defaultFavourites, [1.2, 2, 3.2])
        XCTAssertEqual(WidthSlot.pen(.dashed).defaultFavourites, [1.2, 2, 3.2])
        XCTAssertEqual(WidthSlot.shape.defaultFavourites, [1.2, 2, 3.2])
        XCTAssertEqual(WidthSlot.pen(.pencil).defaultFavourites, [2, 3.2, 5])
        XCTAssertEqual(WidthSlot.highlighter.defaultFavourites, [8, 14, 22])
        XCTAssertEqual(WidthSlot.pen(.ballpoint).storageID, "pen.ballpoint")
        XCTAssertEqual(WidthSlot.highlighter.storageID, "highlighter")
        XCTAssertEqual(WidthSlot.shape.storageID, "shape")
    }

    func testNormalizedClampsAndRounds() {
        let s = WidthSlot.pen(.ballpoint)
        XCTAssertEqual(s.normalized(0.1), 0.5)
        XCTAssertEqual(s.normalized(25), 20)
        XCTAssertEqual(s.normalized(2.34), 2.3, accuracy: 1e-9)
        XCTAssertEqual(s.normalized(.nan), 0.5)
    }

    func testDefaultsWhenNothingStored() {
        let store = makeStore()
        for s in allSlots { XCTAssertEqual(store.favouriteWidths(for: s), s.defaultFavourites) }
    }

    func testSetFavouriteRoundTrips() {
        let store = makeStore()
        store.setFavouriteWidth(7.25, at: 1, for: .pen(.fountain))
        let f = store.favouriteWidths(for: .pen(.fountain))
        XCTAssertEqual(f.count, 3)
        XCTAssertEqual(f[0], 1.2, accuracy: 1e-9); XCTAssertEqual(f[1], 7.3, accuracy: 1e-9); XCTAssertEqual(f[2], 3.2, accuracy: 1e-9)
        XCTAssertEqual(store.favouriteWidths(for: .pen(.ballpoint)), WidthSlot.pen(.ballpoint).defaultFavourites)
        store.setFavouriteWidth(9, at: 3, for: .pen(.fountain))
        store.setFavouriteWidth(9, at: -1, for: .pen(.fountain))
        XCTAssertEqual(store.favouriteWidths(for: .pen(.fountain)), f)
    }

    func testCorruptFavouritesFallBackToDefaults() {
        let d = makeDefaults()
        let store = PenSettingsStore(defaults: d)
        let slot = WidthSlot.pen(.ballpoint)
        let key = "inknote.pen.widthFavourites.\(slot.storageID)"
        let bad: [Any] = [[1.0, 2.0], [1.0, Double.nan, 2.0], [1.0, 2.0, 99.0], "oops"]
        for v in bad {
            d.set(v, forKey: key)
            XCTAssertEqual(store.favouriteWidths(for: slot), slot.defaultFavourites, "\(v)")
        }
    }

    func testOldFifthDotWidthIsNotFavouriteButKept() throws {
        let store = makeStore()
        store.updatePen(.ballpoint, width: 5, current: (RGBA.penPalette[0], 2))
        let ed = try makeEditor(store)
        ed.tool = .pen
        XCTAssertEqual(ed.penStyle, .ballpoint)
        XCTAssertEqual(ed.currentWidth, 5)
        XCTAssertFalse(WidthSlot.isFavourite(5, in: ed.favouriteWidths()))
    }

    func testShapeToolUsesShapeSlot() throws {
        let store = makeStore()
        let ed = try makeEditor(store)
        ed.tool = .shape
        ed.setCurrentWidth(9)
        ed.saveCurrentWidthAsFavourite(at: 0)
        XCTAssertEqual(store.favouriteWidths(for: .shape)[0], 9)
        XCTAssertEqual(store.favouriteWidths(for: .pen(ed.penStyle)), WidthSlot.pen(ed.penStyle).defaultFavourites)
    }

    func testSetCurrentWidthRoutesAndNormalizes() throws {
        let ed = try makeEditor(makeStore())
        ed.tool = .highlighter
        ed.setCurrentWidth(50)
        XCTAssertEqual(ed.highlighterWidth, 40)
        ed.tool = .pen
        ed.setCurrentWidth(0.33)
        XCTAssertEqual(ed.penWidth, 0.5)
    }

    func testSaveFavouriteNotifiesEditor() throws {
        let ed = try makeEditor(makeStore())
        var n = 0
        let c = ed.objectWillChange.sink { n += 1 }
        ed.saveCurrentWidthAsFavourite(at: 2)
        XCTAssertGreaterThanOrEqual(n, 1)
        c.cancel()
    }

    /// Hiển thị độ dày kiểu Việt Nam: dấu phẩy thập phân, không số 0 thừa.
    func testDisplayUsesDecimalComma() {
        XCTAssertEqual(WidthSlot.display(1.2), "1,2")
        XCTAssertEqual(WidthSlot.display(0.5), "0,5")
        XCTAssertEqual(WidthSlot.display(20), "20")
        XCTAssertEqual(WidthSlot.display(7.5), "7,5")
        XCTAssertEqual(WidthSlot.display(3.2000001), "3,2")
    }
}
