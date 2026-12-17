import Foundation

// 只含「跨设备笔迹」需要的最小模型：Mac 与 iPad 端共用同一份定义。
// （iPad 端直接把本文件编进 App，无需链接 LumoraCore.framework。）

/// Page-normalized point (0…1, top-left origin). Anchoring ink to a page —
/// not to screen pixels — keeps it correct across scroll, zoom and platforms.
public struct Point: Codable, Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public func clamped() -> Point {
        Point(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }
}

public struct Stroke: Codable, Identifiable, Equatable {
    public var id: String
    public var points: [Point]
    public var colorHex: String
    public var lineWidth: Double
    public init(id: String = UUID().uuidString, points: [Point],
                colorHex: String, lineWidth: Double) {
        self.id = id; self.points = points
        self.colorHex = colorHex; self.lineWidth = lineWidth
    }
}
