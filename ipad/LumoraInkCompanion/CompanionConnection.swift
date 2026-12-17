import Foundation
import MultipeerConnectivity

@MainActor
final class CompanionConnection: NSObject, ObservableObject {
    static let peerIdentifier: String = {
        let key = "LumoraInkCompanion.PeerIdentifier"
        if let stored = UserDefaults.standard.string(forKey: key) { return stored }
        let value = UUID().uuidString
        UserDefaults.standard.set(value, forKey: key)
        return value
    }()

    @Published private(set) var status = "正在查找 Lumora Mac…"
    @Published private(set) var isConnected = false

    var onDrawing: ((InkSyncPacket) -> Void)?

    private let peerID = MCPeerID(displayName: UIDevice.current.name)
    private var session: MCSession!
    private var browser: MCNearbyServiceBrowser!
    private var invitedPeers = Set<String>()
    /// 自己发出的快照版本号。
    private var ownRevision: UInt64 = 0
    /// 收到的、来自 Mac 的最新快照版本号（两端版本号各自独立递增）。
    private var lastRemoteRevision: UInt64 = 0

    override init() {
        super.init()
        configure()
    }

    func startBrowsing() {
        if browser == nil { configure() }
        browser.startBrowsingForPeers()
        status = "正在查找 Lumora Mac…"
    }

    func disconnect() {
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        invitedPeers.removeAll()
        isConnected = false
        status = "已断开"
    }

    func send(strokes: [Stroke], revision: UInt64, kind: InkSyncPacket.Kind) {
        guard let session, !session.connectedPeers.isEmpty else { return }
        ownRevision = max(ownRevision, revision)
        let packet = InkSyncPacket(kind: kind, revision: ownRevision,
                                   senderID: Self.peerIdentifier, strokes: strokes)
        guard let data = try? JSONEncoder().encode(packet) else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
        } catch {
            status = "同步失败：\(error.localizedDescription)"
        }
    }

    private func configure() {
        let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        self.session = session

        let browser = MCNearbyServiceBrowser(peer: peerID, serviceType: InkSyncServiceName.value)
        browser.delegate = self
        self.browser = browser
    }
}

private enum InkSyncServiceName {
    static let value = "lumora-ink-v1"
}

extension CompanionConnection: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                             withDiscoveryInfo info: [String : String]?) {
        Task { @MainActor in
            guard !self.isConnected,
                  !self.invitedPeers.contains(peerID.displayName),
                  info?["app"] == "Lumora" else { return }
            self.invitedPeers.insert(peerID.displayName)
            self.status = "正在连接：\(peerID.displayName)"
            browser.invitePeer(peerID, to: self.session,
                               withContext: Data(Self.peerIdentifier.utf8), timeout: 20)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in self.invitedPeers.remove(peerID.displayName) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in self.status = "无法查找：\(error.localizedDescription)" }
    }
}

extension CompanionConnection: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID,
                             didChange state: MCSessionState) {
        Task { @MainActor in
            switch state {
            case .connected:
                self.isConnected = true
                self.status = "已连接：\(peerID.displayName)"
                self.browser.stopBrowsingForPeers()
            case .connecting:
                self.status = "正在连接：\(peerID.displayName)"
            case .notConnected:
                self.isConnected = false
                self.status = "连接已断开，正在重试…"
                self.invitedPeers.removeAll()
                self.browser.startBrowsingForPeers()
            @unknown default:
                self.status = "设备状态未知"
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let packet = try? JSONDecoder().decode(InkSyncPacket.self, from: data),
              let packet = packet.validated() else { return }
        Task { @MainActor in
            // 只认对端发来的、且比上一帧更新的快照（Mac 的版本号也单调递增）。
            guard packet.senderID != Self.peerIdentifier,
                  packet.revision > self.lastRemoteRevision else { return }
            self.lastRemoteRevision = packet.revision
            self.onDrawing?(packet)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream,
                             withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
    nonisolated func session(_ session: MCSession, didReceive certificate: [Any]?, fromPeer peerID: MCPeerID,
                             certificateHandler: @escaping (Bool) -> Void) { certificateHandler(true) }
}
