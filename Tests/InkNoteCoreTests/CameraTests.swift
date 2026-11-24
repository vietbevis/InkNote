import XCTest
@testable import InkNoteCore

final class CameraTests: XCTestCase {
    private func assertClose(_ a: CGPoint, _ b: CGPoint, _ tol: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: tol, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: tol, file: file, line: line)
    }

    func testRoundTripTransforms() {
        var rng = SeededRNG(seed: 7)
        for _ in 0..<200 {
            let cam = Camera(offset: CGPoint(x: .random(in: -5000...5000, using: &rng), y: .random(in: -5000...5000, using: &rng)),
                             zoom: .random(in: 0.05...8, using: &rng))
            let p = CGPoint(x: .random(in: -2000...2000, using: &rng), y: .random(in: -2000...2000, using: &rng))
            assertClose(cam.viewToWorld(cam.worldToView(p)), p, 1e-6)
            assertClose(cam.worldToView(cam.viewToWorld(p)), p, 1e-6)
            // transform == worldToView
            assertClose(p.applying(cam.transform), cam.worldToView(p), 1e-6)
        }
    }

    func testOffsetIsWorldPointAtViewTopLeft() {
        let cam = Camera(offset: CGPoint(x: 100, y: -50), zoom: 2)
        assertClose(cam.viewToWorld(.zero), CGPoint(x: 100, y: -50), 1e-9)
        XCTAssertEqual(cam.visibleWorldRect(viewSize: CGSize(width: 800, height: 600)),
                       CGRect(x: 100, y: -50, width: 400, height: 300))
    }

    func testZoomKeepsAnchorFixed() {
        var cam = Camera(offset: CGPoint(x: 37, y: -12), zoom: 1.3)
        let anchor = CGPoint(x: 412, y: 233)
        let before = cam.viewToWorld(anchor)
        cam.zoom(by: 1.7, anchor: anchor)
        XCTAssertEqual(cam.zoom, 1.3 * 1.7, accuracy: 1e-9)
        assertClose(cam.viewToWorld(anchor), before, 1e-6)
        cam.zoom(by: 0.2, anchor: anchor)
        assertClose(cam.viewToWorld(anchor), before, 1e-6)
    }

    func testZoomClamped() {
        var cam = Camera(offset: .zero, zoom: 1)
        cam.zoom(by: 1000, anchor: CGPoint(x: 10, y: 10))
        XCTAssertEqual(cam.zoom, Camera.maxZoom)
        cam.zoom(by: 1e-6, anchor: CGPoint(x: 10, y: 10))
        XCTAssertEqual(cam.zoom, Camera.minZoom)
        XCTAssertEqual(Camera(offset: .zero, zoom: 100).zoom, 8)
        XCTAssertEqual(Camera(offset: .zero, zoom: 0).zoom, 0.05)
        XCTAssertEqual(Camera(offset: .zero, zoom: .nan).zoom, 1)
    }

    func testPanMovesByViewDelta() {
        var cam = Camera(offset: CGPoint(x: 10, y: 10), zoom: 2)
        let w = cam.viewToWorld(CGPoint(x: 50, y: 50))
        cam.pan(byViewDelta: CGSize(width: 30, height: -20))
        // Nội dung đi theo ngón tay: điểm thế giới w giờ nằm ở (80, 30).
        assertClose(cam.worldToView(w), CGPoint(x: 80, y: 30), 1e-9)
    }

    func testFitCentersContent() {
        var cam = Camera()
        let world = CGRect(x: -3000, y: 500, width: 2000, height: 1000)
        let view = CGSize(width: 1000, height: 800)
        cam.fit(world, viewSize: view, padding: 50)
        XCTAssertEqual(cam.zoom, 0.45, accuracy: 1e-9)   // min(900/2000, 700/1000)
        assertClose(cam.worldToView(CGPoint(x: world.midX, y: world.midY)), CGPoint(x: 500, y: 400), 1e-6)
        let vis = cam.visibleWorldRect(viewSize: view)
        XCTAssertTrue(vis.contains(world))
        // Rect rỗng / suy biến không tạo zoom vô hạn.
        cam.fit(CGRect(x: 5, y: 5, width: 0, height: 0), viewSize: view)
        XCTAssertTrue(cam.zoom.isFinite)
        XCTAssertLessThanOrEqual(cam.zoom, Camera.maxZoom)
    }

    func testFitWithTopInsetKeepsContentBelowFloatingPalette() {
        var cam = Camera()
        let world = CGRect(x: 0, y: 0, width: 2000, height: 1000)
        let view = CGSize(width: 1000, height: 800)
        cam.fit(world, viewSize: view, padding: 50, topInset: 64)
        // Vùng khả dụng cao 800 − 64 − 100 = 636 → zoom = min(900/2000, 636/1000)
        XCTAssertEqual(cam.zoom, 0.45, accuracy: 1e-9)
        let top = cam.worldToView(CGPoint(x: 1000, y: 0)).y
        let bottom = cam.worldToView(CGPoint(x: 1000, y: 1000)).y
        XCTAssertGreaterThanOrEqual(top, 64)
        XCTAssertEqual((top + bottom) / 2, 64 + (800 - 64) / 2, accuracy: 1e-6)
    }

    /// Review Focus 4: toạ độ cực lớn và zoom ở hai đầu.
    func testExtremeCoordinates() {
        for ox in [-1_000_000.0, 1_000_000.0] as [CGFloat] {
            for oy in [-1_000_000.0, 1_000_000.0] as [CGFloat] {
                for z in [0.05, 8] as [CGFloat] {
                    let cam = Camera(offset: CGPoint(x: ox, y: oy), zoom: z)
                    for vp in [CGPoint(x: 0, y: 0), CGPoint(x: 1919.37, y: 1079.11), CGPoint(x: 960.5, y: 3.25)] {
                        let w = cam.viewToWorld(vp)
                        XCTAssertLessThan(hypot(cam.worldToView(w).x - vp.x, cam.worldToView(w).y - vp.y), 0.01)
                        let back = cam.viewToWorld(cam.worldToView(w))
                        XCTAssertLessThan(hypot(back.x - w.x, back.y - w.y), 0.01)
                    }
                    // Viewport 1920×1080 pixel ở cả hai backing scale.
                    for backing in [1, 2] as [CGFloat] {
                        let size = CGSize(width: 1920 / backing, height: 1080 / backing)
                        let level = TileMath.level(forZoom: z, backingScale: backing)
                        let keys = TileMath.tiles(covering: cam.visibleWorldRect(viewSize: size), level: level)
                        XCTAssertFalse(keys.isEmpty)
                        XCTAssertLessThanOrEqual(keys.count, 64, "zoom \(z) backing \(backing)")
                        for k in keys {
                            let r = TileMath.worldRect(of: k)
                            XCTAssertTrue(r.minX.isFinite && r.minY.isFinite)
                            XCTAssertTrue(r.intersects(cam.visibleWorldRect(viewSize: size)))
                        }
                    }
                }
            }
        }
    }

    func testNotebookPersistsBoardCamera() throws {
        var nb = Notebook(id: UUID(), title: "B", created: Date(), modified: Date(),
                          pages: [Fixtures.blankPage()], kind: .whiteboard)
        nb.boardCamera = Camera(offset: CGPoint(x: -1234.5, y: 99), zoom: 0.37)
        let back = try JSONDecoder().decode(Notebook.self, from: JSONEncoder().encode(nb))
        XCTAssertEqual(back.boardCamera, nb.boardCamera)
    }

    func testNotebookWithoutCameraDecodesNil() throws {
        let nb = Notebook(id: UUID(), title: "B", created: Date(), modified: Date(), pages: [])
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(nb)) as! [String: Any]
        obj["boardCamera"] = nil
        obj["kind"] = nil
        let back = try JSONDecoder().decode(Notebook.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertNil(back.boardCamera)
        // Camera hỏng (zoom vô lý) được kẹp lại khi giải mã.
        obj["boardCamera"] = ["offset": [1, 2], "zoom": 500]
        let clamped = try JSONDecoder().decode(Notebook.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(clamped.boardCamera?.zoom, 8)
    }
}
