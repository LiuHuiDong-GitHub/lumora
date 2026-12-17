import Foundation

/// Versioned, platform-neutral message exchanged between the macOS reader and
/// the iPad/iPhone PencilKit companion over an encrypted MultipeerConnectivity
/// session. Every update is a complete drawing snapshot, which makes reconnect
/// and dropped intermediate updates safe and idempotent.
public struct InkSyncPacket: Codable, Equatable {
    public static let currentVersion = 1

    public enum Kind: String, Codable {
        case drawing
        case clear
    }

    public var version: Int
    public var kind: Kind
    public var revision: UInt64
    public var senderID: String
    /// 0 = 不限定页码（iPad 端没有页码概念）；>0 表示这一帧属于某页手稿。
    public var pageNumber: Int
    public var strokes: [Stroke]
    public var sentAt: Date

    public init(version: Int = currentVersion,
                kind: Kind = .drawing,
                revision: UInt64 = 0,
                senderID: String = "",
                pageNumber: Int = 0,
                strokes: [Stroke],
                sentAt: Date = Date()) {
        self.version = version
        self.kind = kind
        self.revision = revision
        self.senderID = senderID
        self.pageNumber = pageNumber
        self.strokes = strokes
        self.sentAt = sentAt
    }

    public func validated() -> InkSyncPacket? {
        guard version == Self.currentVersion,
              pageNumber >= 0,
              strokes.count <= 20_000,
              strokes.allSatisfy({ $0.points.count <= 50_000 && $0.points.allSatisfy {
                  $0.x.isFinite && $0.y.isFinite && $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1
              } }) else { return nil }
        return self
    }
}
