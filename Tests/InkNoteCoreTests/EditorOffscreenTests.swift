import XCTest
@testable import InkNoteCore

@MainActor
final class EditorOffscreenTests: XCTestCase {
    private func makeEditor(pages: Int) throws -> NotebookEditor {
        let lib = LibraryStore(root: tempDir("lib"), moveToTrash: false)
        let id = try lib.createNotebook(title: "t", style: .lined, size: .a4Portrait, paperColor: .white)
        let ed = try NotebookEditor(id: id, library: lib)
        ed.mutatePages { ps in
            while ps.count < pages { ps.append(Fixtures.blankPage()) }
        }
        return ed
    }

    func testUndoOnOffscreenPageUpdatesModelAndRevision() throws {
        let ed = try makeEditor(pages: 401)
        let pid = ed.notebook.pages[400].id   // không có host nào đăng ký
        let r0 = ed.revision(of: pid)
        ed.addStroke(Fixtures.line(from: 0, to: 50, y: 10), to: pid)
        let r1 = ed.revision(of: pid)
        XCTAssertGreaterThan(r1, r0)
        ed.undo()
        XCTAssertEqual(ed.notebook.pages[400].strokes.count, 0)
        XCTAssertGreaterThan(ed.revision(of: pid), r1)
        // Cuộn lại: host đăng ký sau đó nhìn thấy dữ liệu đúng, lưới không-gian khớp mô hình.
        XCTAssertEqual(ed.strokeIndices(on: pid, in: CGRect(x: 0, y: 0, width: 600, height: 800)), [])
        ed.redo()
        XCTAssertEqual(ed.strokeIndices(on: pid, in: CGRect(x: 0, y: 0, width: 600, height: 800)), [0])
    }

    func testRegisterAfterOffscreenEditStillGetsRedrawOnNextChange() throws {
        let ed = try makeEditor(pages: 3)
        let pid = ed.notebook.pages[2].id
        ed.addStroke(Fixtures.line(from: 0, to: 50, y: 10), to: pid)
        let host = MockHost(pid)
        ed.register(host)
        ed.undo()
        XCTAssertEqual(host.redraws, 1)
        ed.unregister(pageID: pid)
        ed.redo()
        XCTAssertEqual(host.redraws, 1)
    }

    func testRecyclingBusyPageIsRefused() {
        let l = PageLayout(sizes: Array(repeating: CGSize(width: 595, height: 842), count: 100))
        let visible = l.indices(intersecting: CGRect(x: 0, y: 5000, width: 800, height: 900))
        let keep = l.viewsToKeep(visible: visible, busy: [0])
        XCTAssertTrue(keep.contains(0))
        XCTAssertTrue(visible.allSatisfy(keep.contains))
    }
}
