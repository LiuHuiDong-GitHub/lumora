import Foundation
import ImageIO
#if canImport(AppKit)
import AppKit
#endif

/// 图片解码缓存：稿图照片的性能瓶颈几乎全在「每次重绘都重新解码 PNG」。
///
/// 这里走系统 ImageIO 的快路径：
/// - `CGImageSourceCreateThumbnailAtIndex` 只解码需要的像素（缩略图不再解整张大图）；
/// - `kCGImageSourceShouldCacheImmediately` 让解码发生在后台调用点而不是绘制那一刻；
/// - 解好之后按「图片 id + 目标尺寸」进 `NSCache`，滚动时直接命中，不再抖。
public final class ImageDecodeCache {

    public static let shared = ImageDecodeCache()

    private let cache = NSCache<NSString, NSImageBox>()
    /// id → 该图在缓存里占过的 key（`NSCache` 不支持前缀查询，自己记一份）。
    private var keysByID: [String: Set<String>] = [:]
    private let lock = NSLock()

    private init() {
        cache.countLimit = 200
        cache.totalCostLimit = 160 * 1024 * 1024
    }

    /// 取一张（可限定最长边的）位图。`id` 由调用方保证稳定，命中率才高。
    public func image(id: String, data: Data, maxPixel: Int?) -> PlatformImage? {
        let key = "\(id)|\(maxPixel ?? 0)" as NSString
        if let hit = cache.object(forKey: key) { return hit.image }
        guard let image = Self.decode(data: data, maxPixel: maxPixel) else { return nil }
        let cost = Int(image.size.width * image.size.height * 4)
        cache.setObject(NSImageBox(image), forKey: key, cost: cost)
        lock.lock()
        keysByID[id, default: []].insert(key as String)
        lock.unlock()
        return image
    }

    /// 只查缓存、绝不触发解码：显示层用它挑「已经解好的最高一档」，
    /// 这样切照片时不会把解码挤到主线程去做。
    public func cached(id: String, maxPixel: Int?) -> PlatformImage? {
        cache.object(forKey: "\(id)|\(maxPixel ?? 0)" as NSString)?.image
    }

    public func forget(id: String) {
        lock.lock()
        let keys = keysByID.removeValue(forKey: id) ?? []
        lock.unlock()
        for key in keys { cache.removeObject(forKey: key as NSString) }
    }

    private static func decode(data: Data, maxPixel: Int?) -> PlatformImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData,
                                                       [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }

        var options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
        if let maxPixel {
            options[kCGImageSourceCreateThumbnailFromImageAlways] = true
            options[kCGImageSourceCreateThumbnailWithTransform] = true
            options[kCGImageSourceThumbnailMaxPixelSize] = maxPixel
        }

        let cg = (maxPixel != nil
                  ? CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                  : CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary))
        guard let cg else { return nil }
        #if canImport(AppKit)
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        #else
        return UIImage(cgImage: cg)
        #endif
    }
}

/// `NSCache` 只收 class，把 NSImage 包一层。
private final class NSImageBox {
    let image: PlatformImage
    init(_ image: PlatformImage) { self.image = image }
}

/// 图片缩放 / 编码的小工具（Core 层也要用，所以不挂在 UI 的 PhotoImport 上）。
public enum ImageScaler {
    /// 等比缩放到最长边不超过 `maxPixel`（已经够小就原样返回）。
    public static func resized(_ image: PlatformImage, maxPixel: Int) -> PlatformImage {
        #if canImport(AppKit)
        let size = image.size
        #else
        let size = image.size
        #endif
        let longest = max(size.width, size.height)
        guard longest > CGFloat(maxPixel), longest > 0 else { return image }
        let scale = CGFloat(maxPixel) / longest
        let target = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))

        #if canImport(AppKit)
        let out = NSImage(size: target)
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: target),
                   from: NSRect(origin: .zero, size: size),
                   operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
        #else
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        #endif
    }

    /// JPEG 编码（缩略图用，体积小）。
    public static func jpegData(_ image: PlatformImage, quality: Double = 0.8) -> Data? {
        #if canImport(AppKit)
        var proposed = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg)
            .representation(using: .jpeg, properties: [.compressionFactor: quality])
        #else
        return image.jpegData(compressionQuality: quality)
        #endif
    }
}
