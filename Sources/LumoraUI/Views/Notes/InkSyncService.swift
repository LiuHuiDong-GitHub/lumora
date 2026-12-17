import Foundation
import MultipeerConnectivity
import LumoraCore

/// macOS-side MultipeerConnectivity host. Advertises a local ink session,
/// accepts exactly one companion at a time, and forwards complete PencilKit
/// drawing snapshots to the note-panel callback. The connection is encrypted
/// by MCSession and scoped to the local network; it never sends PDF or note text.
@MainActor
public final class InkSyncService: NSObject, ObservableObject {
    public static let serviceType = "lumora-ink-v1"

    /// 自测：`LUMORA_INK_DEBUG=1` 时把连接与收笔情况写到 /tmp/lumora_ink.log。
    public nonisolated(unsafe) static var debugLogging = ProcessInfo.processInfo.environment["LUMORA_INK_DEBUG"] != nil

    public nonisolated static func log(_ message: String) {
        guard debugLogging else { return }
        let line = "[ink] " + message + "\n"
        let url = URL(fileURLWithPath: "/tmp/lumora_ink.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
    public static let shared = InkSyncService()

    @Published public private(set) var connectedPeerName: String?
    @Published public private(set) var status = "等待 iPad 连接"

    private let peerID = MCPeerID(displayName: Host.current().localizedName ?? "Lumora Mac")
    private var session: MCSession!
    private var advertiser: MCNearbyServiceAdvertiser!
    private var onStrokes: (([Stroke]) -> Void)?
    private var lastReceiveAt = Date.distantPast

    private override init() {
        super.init()
        configure()
    }

    public func start(onStrokes: @escaping ([Stroke]) -> Void) {
        self.onStrokes = onStrokes
        if advertiser == nil { configure() }
        advertiser.startAdvertisingPeer()
        status = "正在等待 iPad 连接"
        Self.log("开始广播 \(Self.serviceType)，本机名 \(peerID.displayName)")
        // 15 秒还没连上就给一句可执行提示（绝大多数情况是 iPad 端没打开 / 网络不通）。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard self.connectedPeerName == nil else { return }
            self.status = "没等到 iPad：请在 iPad 打开「Lumora 手稿同步」并点「连接 Mac」"
            Self.log("15 秒仍无设备连接")
        }
    }

    public func stop() {
        advertiser?.stopAdvertisingPeer()
        session?.disconnect()
        connectedPeerName = nil
        lastReceiveAt = .distantPast   // 重新连上后第一帧必须立刻生效
        status = "未连接"
    }

    public func sendCurrent(_ strokes: [Stroke]) {
        guard let session, !session.connectedPeers.isEmpty,
              let data = try? JSONEncoder().encode(InkSyncPacket(strokes: strokes)) else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
        } catch {
            status = "同步失败：\(error.localizedDescription)"
        }
    }

    /// 解析并派发一帧同步数据。抽成独立方法，测试可以直接喂字节，不必真的联网。
    /// - Parameter throttled: 真机上 PencilKit 会高频发帧，这里限到 30 帧/秒。
    @discardableResult
    public func ingest(_ data: Data, peerName: String? = nil, throttled: Bool = true) -> InkSyncPacket? {
        guard data.count <= 8 * 1024 * 1024,
              let packet = try? JSONDecoder().decode(InkSyncPacket.self, from: data),
              let packet = packet.validated() else { return nil }
        if throttled {
            guard Date().timeIntervalSince(lastReceiveAt) >= 1.0 / 30.0 else { return nil }
        }
        lastReceiveAt = Date()
        Self.log("收到第 \(packet.revision) 帧：\(packet.strokes.count) 笔（来自 \(packet.senderID)）")
        onStrokes?(packet.kind == .clear ? [] : packet.strokes)
        if let peerName { status = "接收中：\(peerName)" }
        return packet
    }

    private func configure() {
        let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        self.session = session

        let advertiser = MCNearbyServiceAdvertiser(peer: peerID,
                                                    discoveryInfo: ["app": "Lumora", "role": "mac"],
                                                    serviceType: Self.serviceType)
        advertiser.delegate = self
        self.advertiser = advertiser
    }
}

extension InkSyncService: MCSessionDelegate {
    public nonisolated func session(_ session: MCSession, peer peerID: MCPeerID,
                             didChange state: MCSessionState) {
        Task { @MainActor in
            switch state {
            case .connected:
                self.connectedPeerName = peerID.displayName
                self.status = "已连接：\(peerID.displayName)"
                Self.log("已连接 \(peerID.displayName)")
            case .connecting:
                self.status = "正在连接：\(peerID.displayName)"
            case .notConnected:
                self.connectedPeerName = nil
                self.status = "连接已断开"
                Self.log("连接断开 \(peerID.displayName)")
            @unknown default:
                self.status = "设备状态未知"
            }
        }
    }

    public nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            _ = self.ingest(data, peerName: peerID.displayName)
        }
    }

    public nonisolated func session(_ session: MCSession, didReceive stream: InputStream,
                             withName streamName: String, fromPeer peerID: MCPeerID) {}
    public nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, with progress: Progress) {}
    public nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
    public nonisolated func session(_ session: MCSession, didReceive certificate: [Any]?, fromPeer peerID: MCPeerID,
                             certificateHandler: @escaping (Bool) -> Void) { certificateHandler(true) }
}

extension InkSyncService: MCNearbyServiceAdvertiserDelegate {
    public nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser,
                                didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?,
                                invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        Task { @MainActor in
            guard self.session.connectedPeers.isEmpty else {
                invitationHandler(false, nil)
                return
            }
            invitationHandler(true, self.session)
        }
    }

    public nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        InkSyncService.log("广播失败：\(error.localizedDescription)")
        Task { @MainActor in self.status = "无法广播：\(error.localizedDescription)" }
    }
}
