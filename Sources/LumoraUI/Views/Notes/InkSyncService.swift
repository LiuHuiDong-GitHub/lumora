import Foundation
import MultipeerConnectivity
import LumoraCore

/// macOS 侧的连续互通 / 局域网笔迹服务：Advertiser 端，等待 iPad/iPhone
/// 的手稿同步伴侣连接，并把 Mac 端的本地笔迹反向推回去。
///
/// 协议见 `LumoraCore.InkSyncPacket`：双端交换**整图快照**（带单调递增的
/// `revision`），天然幂等，断线重连/丢帧都不会出现笔迹错乱。
@MainActor
public final class InkSyncService: NSObject, ObservableObject {
    public static let serviceType = "lumora-ink-v1"
    public static let shared = InkSyncService()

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

    @Published public private(set) var connectedPeerName: String?
    @Published public private(set) var status = "等待 iPad 连接"

    private let peerID = MCPeerID(displayName: Host.current().localizedName ?? "Lumora Mac")
    private var session: MCSession!
    private var advertiser: MCNearbyServiceAdvertiser!
    private var onStrokes: (([Stroke]) -> Void)?

    /// 上一条收到的快照，面板关闭期间会先缓存在这里，打开面板时补齐。
    @Published public private(set) var lastReceivedPacket: InkSyncPacket?

    /// 用于「反向同步」的单调递增版本号（Mac 端发出的快照）。
    private var outgoingRevision: UInt64 = 0

    /// 正在把远端笔迹落到画布时为 true；此时本地变更不回发，避免回声环。
    private var applyingRemote = false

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
        lastReceiveAt = .distantPast
        status = "未连接"
    }

    /// Mac 端本地笔迹有变动时调用：把整张图画发给 iPad。
    public func sendCurrent(_ strokes: [Stroke]) {
        guard !applyingRemote,
              let session, !session.connectedPeers.isEmpty,
              let data = try? packet(kind: .drawing, strokes: strokes) else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
        } catch {
            status = "同步失败：\(error.localizedDescription)"
        }
    }

    /// 清空笔迹也同步过去。
    public func sendClear() {
        guard let session, !session.connectedPeers.isEmpty,
              let data = try? packet(kind: .clear, strokes: []) else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
        } catch {
            status = "同步失败：\(error.localizedDescription)"
        }
    }

    /// 把远端快照缓存起来：面板打开后会自动消费并铺到画布。
    public func buffer(_ packet: InkSyncPacket) {
        lastReceivedPacket = packet
        status = "有新笔迹待补齐：\(packet.senderID)"
    }

    /// 面板打开时调用：把缓存的笔迹交还，并从缓存里移除。
    public func consumeBuffered() -> InkSyncPacket? {
        defer { lastReceivedPacket = nil }
        return lastReceivedPacket
    }

    /// 解析并派发一帧同步数据。抽成独立方法，测试可直接喂字节。
    @discardableResult
    public func ingest(_ data: Data, peerName: String? = nil, throttled: Bool = true) -> InkSyncPacket? {
        guard data.count <= 8 * 1024 * 1024,
              let packet = try? JSONDecoder().decode(InkSyncPacket.self, from: data),
              let packet = packet.validated() else { return nil }
        // 只接收对端发来的，自己发出的不回声。
        if packet.senderID == peerID.displayName { return nil }
        if throttled {
            guard Date().timeIntervalSince(lastReceiveAt) >= 1.0 / 30.0 else { return nil }
        }
        lastReceiveAt = Date()
        lastReceivedPacket = packet
        onStrokes?(packet.kind == .clear ? [] : packet.strokes)
        if let peerName { status = "接收中：\(peerName)" }
        Self.log("收到第 \(packet.revision) 帧：\(packet.strokes.count) 笔（来自 \(packet.senderID)）")
        return packet
    }

    private func packet(kind: InkSyncPacket.Kind, strokes: [Stroke]) throws -> Data {
        outgoingRevision &+= 1
        return try JSONEncoder().encode(InkSyncPacket(kind: kind,
                                                      revision: outgoingRevision,
                                                      senderID: peerID.displayName,
                                                      pageNumber: 0,
                                                      strokes: strokes))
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
