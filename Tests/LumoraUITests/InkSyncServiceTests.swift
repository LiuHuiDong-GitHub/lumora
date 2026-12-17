import XCTest
import SwiftUI
import Foundation
@testable import LumoraUI
@testable import LumoraCore

/// `InkSyncService` 的确定性测试：直接喂字节走完整的「校验 → 派发 → 状态」路径，
/// 不依赖 Bonjour（真实链路由 `InkSyncLiveTests` 覆盖，环境不支持时自动跳过）。
@MainActor
final class InkSyncServiceTests: XCTestCase {

    override func tearDown() async throws {
        InkSyncService.shared.stop()
        try await super.tearDown()
    }

    private func makePacket(revision: UInt64 = 1, kind: InkSyncPacket.Kind = .drawing,
                            strokes: [Stroke]) -> Data {
        (try? JSONEncoder().encode(InkSyncPacket(kind: kind, revision: revision,
                                                 senderID: "ipad-1", strokes: strokes))) ?? Data()
    }

    private func sampleStrokes() -> [Stroke] {
        [Stroke(points: [Point(x: 0.1, y: 0.2), Point(x: 0.3, y: 0.4)],
                colorHex: "#202020", lineWidth: 2)]
    }

    func testIngestDeliversValidatedStrokes() {
        var received: [[Stroke]] = []
        InkSyncService.shared.start { received.append($0) }
        defer { InkSyncService.shared.stop() }

        let data = makePacket(strokes: sampleStrokes())
        let packet = InkSyncService.shared.ingest(data, peerName: "iPad", throttled: false)

        XCTAssertEqual(packet?.revision, 1)
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.first?.points.count, 2)
        XCTAssertEqual(InkSyncService.shared.status, "接收中：iPad")
    }

    func testIngestClearYieldsEmptyStrokes() {
        var received: [[Stroke]] = []
        InkSyncService.shared.start { received.append($0) }
        defer { InkSyncService.shared.stop() }

        let data = makePacket(kind: .clear, strokes: [])
        XCTAssertNotNil(InkSyncService.shared.ingest(data, throttled: false))
        XCTAssertEqual(received.count, 1)
        XCTAssertTrue(received[0].isEmpty)
    }

    func testIngestRejectsGarbageAndOutOfRangeData() {
        var received: [[Stroke]] = []
        InkSyncService.shared.start { received.append($0) }
        defer { InkSyncService.shared.stop() }

        XCTAssertNil(InkSyncService.shared.ingest(Data("not json".utf8), throttled: false))
        XCTAssertNil(InkSyncService.shared.ingest(Data(repeating: 0, count: 9 * 1024 * 1024),
                                                  throttled: false))
        let bad = Stroke(points: [Point(x: 2.0, y: 0.5)], colorHex: "#000000", lineWidth: 2)
        XCTAssertNil(InkSyncService.shared.ingest(makePacket(strokes: [bad]), throttled: false))
        XCTAssertTrue(received.isEmpty, "非法数据不应触达手稿")
    }

    func testThrottleDropsBurstFramesButNotFirst() {
        var received: [[Stroke]] = []
        InkSyncService.shared.start { received.append($0) }
        defer { InkSyncService.shared.stop() }

        let data = makePacket(strokes: sampleStrokes())
        XCTAssertNotNil(InkSyncService.shared.ingest(data, throttled: true))
        XCTAssertNil(InkSyncService.shared.ingest(data, throttled: true), "同一帧间隔内的突发帧应被丢弃")
        XCTAssertEqual(received.count, 1)
    }

    func testStopResetsConnectionStatus() {
        InkSyncService.shared.start { _ in }
        InkSyncService.shared.stop()
        XCTAssertNil(InkSyncService.shared.connectedPeerName)
        XCTAssertEqual(InkSyncService.shared.status, "未连接")
    }

    func testReceivedPacketIsBufferedAndConsumedOnce() {
        InkSyncService.shared.start { _ in }
        defer { InkSyncService.shared.stop() }

        let data = makePacket(revision: 5, strokes: sampleStrokes())
        XCTAssertNotNil(InkSyncService.shared.ingest(data, throttled: false))
        XCTAssertEqual(InkSyncService.shared.lastReceivedPacket?.revision, 5)

        // 面板打开时补一次，补完即清空，避免重复覆盖用户后续的草稿。
        XCTAssertEqual(InkSyncService.shared.consumeBuffered()?.revision, 5)
        XCTAssertNil(InkSyncService.shared.consumeBuffered())
        XCTAssertNil(InkSyncService.shared.lastReceivedPacket)
    }

    func testOwnPacketsAreNotEchoed() {
        var received: [[Stroke]] = []
        InkSyncService.shared.start { received.append($0) }
        defer { InkSyncService.shared.stop() }

        // 用本机显示名当 senderID，模拟「自己发出的包被自己收到」。
        let hostName = Host.current().localizedName ?? "Lumora Mac"
        let echo = try? JSONEncoder().encode(InkSyncPacket(kind: .drawing, revision: 9,
                                                            senderID: hostName,
                                                            strokes: sampleStrokes()))
        XCTAssertNotNil(echo)
        XCTAssertNil(InkSyncService.shared.ingest(echo!, throttled: false))
        XCTAssertTrue(received.isEmpty)
    }

    func testServiceTypeIsValidBonjourType() {
        // RFC 6763：服务类型 ≤15 字符、只允许小写字母数字与连字符。
        let type = InkSyncService.serviceType
        XCTAssertLessThanOrEqual(type.count, 15)
        XCTAssertTrue(type.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" })
    }
}
