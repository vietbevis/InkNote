import XCTest
@testable import InkNoteCore

final class StrokeCodingTests: XCTestCase {
    private func json(_ obj: Any) throws -> Data { try JSONSerialization.data(withJSONObject: obj) }

    func testRoundtripUsesCompactKey() throws {
        let s = Fixtures.stroke([(1.5, 2.25), (3, 4), (5.5, 6.75)], color: RGBA(0.1, 0.2, 0.3, 0.4), width: 3.5)
        let data = try JSONEncoder().encode(s)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(obj["p"] as? String, "p phải là base64 của Data")
        XCTAssertNil(obj["pts"])
        let back = try JSONDecoder().decode(Stroke.self, from: data)
        XCTAssertEqual(back.id, s.id)
        XCTAssertEqual(back.kind, s.kind)
        XCTAssertEqual(back.color, s.color)
        XCTAssertEqual(back.width, s.width)
        XCTAssertEqual(back.points, s.points)   // các giá trị chọn sao cho chính xác trong Float32
        XCTAssertEqual(back.bounds, s.bounds)
    }

    func testPackedLayoutIsLittleEndianFloat32Triples() throws {
        let sp = Stroke(kind: .pen, color: .ink, width: 2, points: [InkPoint(x: 1, y: 2, pressure: 0.5)])
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(sp)) as? [String: Any])
        let data = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(obj["p"] as? String)))
        XCTAssertEqual(Array(data), [0x00, 0x00, 0x80, 0x3F,    // 1.0
                                     0x00, 0x00, 0x00, 0x40,    // 2.0
                                     0x00, 0x00, 0x00, 0x3F])   // 0.5
    }

    func testRoundtripManyRandomPoints() throws {
        var rng = SeededRNG(seed: 7)
        let s = Fixtures.randomStroke(&rng)
        let back = try JSONDecoder().decode(Stroke.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.points.count, s.points.count)
        for (a, b) in zip(back.points, s.points) {
            XCTAssertEqual(a.x, b.x, accuracy: 1e-3)
            XCTAssertEqual(a.y, b.y, accuracy: 1e-3)
            XCTAssertEqual(a.pressure, b.pressure, accuracy: 1e-5)
        }
    }

    func testEmptyStrokeRoundtrip() throws {
        let s = Stroke(kind: .pen, color: .ink, width: 2, points: [])
        let back = try JSONDecoder().decode(Stroke.self, from: JSONEncoder().encode(s))
        XCTAssertTrue(back.points.isEmpty)
    }

    func testLegacyPtsFormatDecodes() throws {
        let id = UUID()
        let color: [String: Any] = ["r": 0.1, "g": 0.2, "b": 0.3, "a": 1.0]
        let obj: [String: Any] = ["id": id.uuidString, "kind": "highlighter", "color": color, "width": 14,
                                  "pts": [1.0, 2.0, 1.0, 3.0, 4.0, 0.5]]
        let s = try JSONDecoder().decode(Stroke.self, from: try json(obj))
        XCTAssertEqual(s.id, id)
        XCTAssertEqual(s.kind, .highlighter)
        XCTAssertEqual(s.width, 14)
        XCTAssertEqual(s.points, [InkPoint(x: 1, y: 2, pressure: 1), InkPoint(x: 3, y: 4, pressure: 0.5)])
    }

    func testPrefersPackedOverLegacy() throws {
        let packed = Stroke.encodePacked(Fixtures.points([(9, 9)]))
        let obj: [String: Any] = ["id": UUID().uuidString, "kind": "pen",
                                  "color": ["r": 0, "g": 0, "b": 0, "a": 1], "width": 2,
                                  "p": packed.base64EncodedString(), "pts": [1.0, 2.0, 1.0]]
        let s = try JSONDecoder().decode(Stroke.self, from: try json(obj))
        XCTAssertEqual(s.points, [InkPoint(x: 9, y: 9, pressure: 1)])
    }

    func testMissingBothKeysFails() throws {
        let obj: [String: Any] = ["id": UUID().uuidString, "kind": "pen",
                                  "color": ["r": 0, "g": 0, "b": 0, "a": 1], "width": 2]
        XCTAssertThrowsError(try JSONDecoder().decode(Stroke.self, from: try json(obj)))
    }

    func testTruncatedPackedDataIgnoresPartialTriple() throws {
        var data = Stroke.encodePacked(Fixtures.points([(1, 2), (3, 4)]))
        data.append(contentsOf: [1, 2, 3])
        XCTAssertEqual(Stroke.decodePacked(data).count, 2)
    }

    func testUnknownStyleDecodesAsBallpoint() throws {
        let s = Fixtures.stroke([(1, 2), (3, 4)])
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        obj["st"] = "futureStyle"
        let back = try JSONDecoder().decode(Stroke.self, from: json(obj))
        XCTAssertEqual(back.style, .ballpoint)
        XCTAssertEqual(back.points, s.points)
        XCTAssertNil(try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(back)) as? [String: Any])["st"])
    }
}
