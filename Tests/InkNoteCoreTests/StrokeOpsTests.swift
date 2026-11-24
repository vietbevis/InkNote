import XCTest
@testable import InkNoteCore

final class StrokeOpsTests: XCTestCase {
    func testDistanceSq() {
        XCTAssertEqual(StrokeOps.distanceSq(CGPoint(x: 5, y: 3), CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)), 9, accuracy: 1e-9)
        // Ngoài đầu đoạn: khoảng cách tới đầu mút.
        XCTAssertEqual(StrokeOps.distanceSq(CGPoint(x: -3, y: 4), CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)), 25, accuracy: 1e-9)
    }

    func testHits() {
        let s = Fixtures.line(from: 0, to: 100, y: 0)
        XCTAssertTrue(StrokeOps.hits(s, samples: [CGPoint(x: 50, y: 3)], radius: 5))
        XCTAssertFalse(StrokeOps.hits(s, samples: [CGPoint(x: 50, y: 20)], radius: 5))
        XCTAssertFalse(StrokeOps.hits(s, samples: [], radius: 5))
        let dot = Fixtures.stroke([(10, 10)])
        XCTAssertTrue(StrokeOps.hits(dot, samples: [CGPoint(x: 12, y: 10)], radius: 3))
    }

    func testPartialEraseSplitsLineIntoTwoPieces() throws {
        let s = Fixtures.line(from: 0, to: 100, y: 0)
        let pieces = try XCTUnwrap(StrokeOps.erase(s, samples: [CGPoint(x: 50, y: 0)], radius: 6))
        XCTAssertEqual(pieces.count, 2)
        for p in pieces {
            XCTAssertGreaterThan(p.points.count, 1)
            XCTAssertEqual(p.kind, s.kind)
            XCTAssertEqual(p.color, s.color)
            XCTAssertEqual(p.width, s.width)
            XCTAssertNotEqual(p.id, s.id)
            for pt in p.points { XCTAssertGreaterThan(abs(pt.x - 50), 5.9) }
        }
        XCTAssertLessThan(pieces[0].bounds.maxX, pieces[1].bounds.minX)
    }

    func testPartialEraseUntouchedReturnsNil() {
        let s = Fixtures.line(from: 0, to: 100, y: 0)
        XCTAssertNil(StrokeOps.erase(s, samples: [CGPoint(x: 50, y: 50)], radius: 5))
    }

    func testPartialEraseCoveringEverythingLeavesNothing() throws {
        let s = Fixtures.line(from: 0, to: 20, y: 0)
        let pieces = try XCTUnwrap(StrokeOps.erase(s, samples: [CGPoint(x: 10, y: 0)], radius: 50))
        XCTAssertTrue(pieces.isEmpty)
    }

    func testStraightenNearlyStraight() throws {
        let pts = Fixtures.points([(0, 0), (30, 1), (60, -1), (100, 2)])
        let out = try XCTUnwrap(StrokeOps.straightenedIfNearlyStraight(pts))
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].x, 0)
        XCTAssertEqual(out[1].x, 100)
        XCTAssertEqual(out[1].y, out[0].y)   // gần nằm ngang → ngang hẳn
    }

    func testStraightenRejectsCurvesAndShortStrokes() {
        XCTAssertNil(StrokeOps.straightenedIfNearlyStraight(Fixtures.points([(0, 0), (50, 40), (100, 0)])))
        XCTAssertNil(StrokeOps.straightenedIfNearlyStraight(Fixtures.points([(0, 0), (5, 0), (10, 0)])))
    }
}
