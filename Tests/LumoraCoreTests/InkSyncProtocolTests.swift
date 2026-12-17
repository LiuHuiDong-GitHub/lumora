import XCTest
@testable import LumoraCore

/// MultipeerConnectivity 画笔同步协议包的编码 / 校验逻辑。
final class InkSyncProtocolTests: XCTestCase {

    private func stroke(points: [LumoraCore.Point]) -> LumoraCore.Stroke {
        LumoraCore.Stroke(points: points, colorHex: "#202020", lineWidth: 2)
    }

    func testRoundTrip() throws {
        let packet = InkSyncPacket(
            kind: .drawing,
            revision: 3,
            senderID: "ipad-abc",
            strokes: [
                stroke(points: [LumoraCore.Point(x: 0.1, y: 0.2), LumoraCore.Point(x: 0.4, y: 0.5)]),
                stroke(points: [LumoraCore.Point(x: 0.5, y: 0.5)]),
            ],
            sentAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let data = try JSONEncoder().encode(packet)
        let decoded = try JSONDecoder().decode(InkSyncPacket.self, from: data)
        XCTAssertEqual(decoded, packet)
        XCTAssertEqual(decoded.senderID, "ipad-abc")
    }

    func testClearPacketEncodesEmptyStrokes() throws {
        let packet = InkSyncPacket(kind: .clear, revision: 1, senderID: "mac", strokes: [])
        let data = try JSONEncoder().encode(packet)
        let decoded = try JSONDecoder().decode(InkSyncPacket.self, from: data)
        XCTAssertEqual(decoded.kind, .clear)
        XCTAssertTrue(decoded.strokes.isEmpty)
    }

    func testRejectsWrongVersion() {
        var packet = InkSyncPacket(kind: .drawing, revision: 1, senderID: "a", strokes: [])
        packet.version = 999
        XCTAssertNil(packet.validated())
    }

    func testRejectsOutOfRangeCoordinates() {
        var packet = InkSyncPacket(kind: .drawing, revision: 1, senderID: "a",
                                   strokes: [stroke(points: [LumoraCore.Point(x: 1.5, y: 0.5)])])
        XCTAssertNil(packet.validated())
    }

    func testRejectsNaN() {
        var packet = InkSyncPacket(kind: .drawing, revision: 1, senderID: "a",
                                   strokes: [stroke(points: [LumoraCore.Point(x: Double.nan, y: 0.5)])])
        XCTAssertNil(packet.validated())
    }

    func testRejectsTooManyStrokes() {
        let tooMany = (0..<20_001).map { _ in stroke(points: [LumoraCore.Point(x: 0.1, y: 0.1)]) }
        var packet = InkSyncPacket(kind: .drawing, revision: 1, senderID: "a", strokes: tooMany)
        XCTAssertNil(packet.validated())
    }

    func testAcceptsBoundaryValues() {
        let packet = InkSyncPacket(kind: .drawing, revision: 1, senderID: "a",
                                   strokes: [stroke(points: [LumoraCore.Point(x: 0, y: 0),
                                                           LumoraCore.Point(x: 1, y: 1)])])
        XCTAssertNotNil(packet.validated())
    }

    func testEmptyDrawingIsAccepted() {
        let packet = InkSyncPacket(kind: .drawing, revision: 1, senderID: "a", strokes: [])
        XCTAssertNotNil(packet.validated())
    }
}
