import XCTest
import SwiftUI
import MultipeerConnectivity
@testable import LumoraUI
@testable import LumoraCore

/// MultipeerConnectivity 画笔实时同步的环回测试：同一个进程里把
/// `MCNearbyServiceAdvertiser`（Mac 端）和 `MCNearbyServiceBrowser`（iPad 端）
/// 配成一对，验证发现 → 邀请 → 建链 → 传笔迹整条链路。
@MainActor
final class InkSyncLiveTests: XCTestCase {

    private var sessions: [MCSession] = []

    override func tearDown() async throws {
        for session in sessions { session.disconnect() }
        sessions.removeAll()
        try await super.tearDown()
    }

    func testLiveInkSnapshotRoundTrip() async throws {
        let macPeer = MCPeerID(displayName: "Lumora Mac Test")
        let iPadPeer = MCPeerID(displayName: "iPad Test")

        let macSession = MCSession(peer: macPeer, securityIdentity: nil,
                                   encryptionPreference: .required)
        let iPadSession = MCSession(peer: iPadPeer, securityIdentity: nil,
                                    encryptionPreference: .required)
        sessions = [macSession, iPadSession]

        let inbox = InkSyncInbox()
        macSession.delegate = ReceivingDelegate { packet in inbox.store(packet) }
        iPadSession.delegate = ReceivingDelegate { _ in }

        let advertiser = MCNearbyServiceAdvertiser(
            peer: macPeer,
            discoveryInfo: ["app": "Lumora", "role": "mac"],
            serviceType: InkSyncService.serviceType
        )
        advertiser.delegate = AutoAcceptDelegate(session: macSession)
        let browser = MCNearbyServiceBrowser(peer: iPadPeer,
                                             serviceType: InkSyncService.serviceType)
        browser.delegate = AutoInviteDelegate(session: iPadSession)
        addTeardownBlock {
            advertiser.stopAdvertisingPeer()
            browser.stopBrowsingForPeers()
        }

        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()

        // 1) 等两个会话真正连上；xctest 进程没有 App 沙盒与本地网络授权，
        //    Bonjour 环回并非在所有环境下可用 —— 不可用时跳过而不是判失败。
        let connected = try await waitUntil(timeout: 10) {
            !macSession.connectedPeers.isEmpty && !iPadSession.connectedPeers.isEmpty
        }
        if !connected {
            throw XCTSkip("当前环境无法建立 MultipeerConnectivity 环回会话（Bonjour 不可用）")
        }

        // 2) iPad 发一帧笔迹快照 → Mac 端应还原出等价内容。
        let strokes: [Stroke] = [
            Stroke(points: [Point(x: 0.1, y: 0.2), Point(x: 0.4, y: 0.5)],
                   colorHex: "#FF3B30", lineWidth: 3),
            Stroke(points: [Point(x: 0.5, y: 0.5), Point(x: 0.6, y: 0.7)],
                   colorHex: "#007AFF", lineWidth: 2),
        ]
        let packet = InkSyncPacket(kind: .drawing, revision: 7,
                                   senderID: "ipad-1", strokes: strokes)
        try iPadSession.send(try JSONEncoder().encode(packet),
                             toPeers: iPadSession.connectedPeers, with: .reliable)

        try await waitOrFail(timeout: 5, description: "Mac 收到笔迹快照") {
            inbox.latest?.revision == 7
        }
        let received = try XCTUnwrap(inbox.latest)
        XCTAssertEqual(received.kind, .drawing)
        XCTAssertEqual(received.senderID, "ipad-1")
        XCTAssertEqual(received.strokes.count, 2)
        XCTAssertEqual(received.strokes[0].colorHex, "#FF3B30")
        XCTAssertEqual(received.strokes[1].lineWidth, 2, accuracy: 0.001)
        XCTAssertEqual(received.strokes[0].points.first, Point(x: 0.1, y: 0.2))

        // 3) 「清空」也要能传过来（空笔迹 + clear 语义）。
        let clear = InkSyncPacket(kind: .clear, revision: 8, senderID: "ipad-1", strokes: [])
        try iPadSession.send(try JSONEncoder().encode(clear),
                             toPeers: iPadSession.connectedPeers, with: .reliable)

        try await waitOrFail(timeout: 5, description: "Mac 收到清空") {
            inbox.latest?.revision == 8 && inbox.latest?.strokes.isEmpty == true
        }
        XCTAssertEqual(inbox.latest?.kind, .clear)
    }

    /// 轮询等待条件成立（MultipeerConnectivity 的握手是异步的）。
    /// 返回是否在超时前满足；只有最后一处「必须成立」的断言才用 `expect`。
    private func waitUntil(timeout: TimeInterval,
                           _ condition: () -> Bool) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    private func waitOrFail(timeout: TimeInterval, description: String,
                            _ condition: () -> Bool) async throws {
        let ok = try await waitUntil(timeout: timeout, condition)
        XCTAssertTrue(ok, "超时未满足：\(description)")
    }
}

// MARK: - 测试替身

/// 线程安全的收件箱：MC 回调在后台队列，断言在主线程。
private final class InkSyncInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: InkSyncPacket?

    func store(_ packet: InkSyncPacket) {
        lock.lock(); stored = packet; lock.unlock()
    }

    var latest: InkSyncPacket? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
}

private final class ReceivingDelegate: NSObject, MCSessionDelegate {
    private let onPacket: @Sendable (InkSyncPacket) -> Void
    init(onPacket: @escaping @Sendable (InkSyncPacket) -> Void) { self.onPacket = onPacket }

    func session(_ session: MCSession, peer peerID: MCPeerID,
                 didChange state: MCSessionState) {}

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let packet = try? JSONDecoder().decode(InkSyncPacket.self, from: data),
              packet.validated() != nil else { return }
        onPacket(packet)
    }

    func session(_ session: MCSession, didReceive stream: InputStream,
                 withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
    func session(_ session: MCSession, didReceive certificate: [Any]?, fromPeer peerID: MCPeerID,
                 certificateHandler: @escaping (Bool) -> Void) { certificateHandler(true) }
}

/// 广播端：自动接受任何一个 iPad 的邀请。
private final class AutoAcceptDelegate: NSObject, MCNearbyServiceAdvertiserDelegate {
    private let session: MCSession
    init(session: MCSession) { self.session = session }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser,
                    didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?,
                    invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(true, session)
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser,
                    didNotStartAdvertisingPeer error: Error) {}
}

/// 浏览端：发现第一台 Mac 就邀请。
private final class AutoInviteDelegate: NSObject, MCNearbyServiceBrowserDelegate {
    private let session: MCSession
    private var invited = Set<String>()

    init(session: MCSession) { self.session = session }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                 withDiscoveryInfo info: [String: String]?) {
        guard !invited.contains(peerID.displayName) else { return }
        invited.insert(peerID.displayName)
        browser.invitePeer(peerID, to: session, withContext: nil, timeout: 10)
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
    func browser(_ browser: MCNearbyServiceBrowser,
                 didNotStartBrowsingForPeers error: Error) {}
}
