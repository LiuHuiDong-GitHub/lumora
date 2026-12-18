import Foundation
import ImageIO
import UniformTypeIdentifiers
import LumoraCore
#if canImport(AppKit)
import AppKit
#endif

/// 纸稿照片的导入管线。
///
/// 以前把系统相册拿到的原始 Data 直接过一遍 `NSImage → TIFF → PNG`：
/// 对一张 12MP 的照片就是「全解码 + 全尺寸重编码」，既慢（几百毫秒，还在主线程），
/// 又让 `.lumora` 里塞进几十 MB 的 base64，导致自动保存也跟着卡。
///
/// 现在走 ImageIO 的快路径：只解码到需要的尺寸（默认最长边 2048），
/// 再编码成 JPEG。同一张纸稿照片体积通常降到原来的 1/10 ～ 1/30，
/// 解码也快了数倍，而肉眼几乎看不出差别。
public enum PhotoImport {

    /// 把任意图片数据规整成「最长边 ≤ maxPixel 的 JPEG」。
    /// 解析失败时原样返回，绝不丢用户照片。
    public static func normalize(_ data: Data, maxPixel: Int = 2048) -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return data }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return data
        }
        #if canImport(AppKit)
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) ?? data
        #else
        return data
        #endif
    }

    /// 提前把缩略图解出来，滚动时就不必在绘制那一刻现解。
    public static func prewarmThumbnails(_ photos: [(id: String, data: Data)],
                                         maxPixel: Int = 160) {
        for photo in photos {
            _ = ImageDecodeCache.shared.image(id: photo.id, data: photo.data, maxPixel: maxPixel)
        }
    }
}
