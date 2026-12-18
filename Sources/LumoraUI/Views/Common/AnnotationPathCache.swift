import Foundation
import SwiftUI
import LumoraCore
#if canImport(AppKit)
import AppKit
#endif

/// 笔迹路径缓存。
///
/// `DrawOverlayView` 每帧要把可见页的每笔迹都重新构造 `Path`（遍历每个点、
/// 做归一化、加 line）。同一笔迹在滚动/缩放/页面切换来回出现时会被反复
/// 构造。这里按「注解 ID + 笔迹索引」缓存已归一化到 0…1 坐标空间的 `Path`，
/// 画的时候只做一次仿射变换（GPU 完成），CPU 上只做 `Path` 对象的复用。
///
/// `Stroke` 没有 ID，用调用方传入的 `annotationID + index` 作为键；笔迹一经
/// 提交就不可变，所以缓存无需失效。
public final class AnnotationPathCache {
    public static let shared = AnnotationPathCache()
    private init() {}

    private let cache = NSCache<NSString, PathBox>()

    /// 缓存命中返回已有 Path；未命中则构造并缓存。
    public func path(for stroke: Stroke, key: String) -> Path {
        if let box = cache.object(forKey: key as NSString) { return box.path }
        let path = Self.makePath(stroke)
        let cost = max(1, stroke.points.count * 4)
        cache.setObject(PathBox(path), forKey: key as NSString, cost: cost)
        return path
    }

    /// 把归一化点（0…1，原点左上）构成一条 Path（不做页面映射，映射留给画的时候）。
    private static func makePath(_ stroke: Stroke) -> Path {
        guard stroke.points.count > 1 else { return Path() }
        var path = Path()
        let first = stroke.points[0].clamped()
        path.move(to: CGPoint(x: first.x, y: first.y))
        for p in stroke.points.dropFirst() {
            let pp = p.clamped()
            path.addLine(to: CGPoint(x: pp.x, y: pp.y))
        }
        return path
    }
}

/// NSCache 只收 class。
private final class PathBox { let path: Path; init(_ p: Path) { self.path = p } }
