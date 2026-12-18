import Foundation
import PDFKit
import CoreGraphics
#if canImport(AppKit)
import AppKit
#endif

/// Renders page thumbnails on a background serial queue with an in-memory
/// cache, so the sidebar never blocks the main thread. Callers can also
/// prefetch pages near the current one for "nearest-first" smoothness.
///
/// 三级缓存：内存 LRU → 磁盘（`~/Library/Caches/Lumora/Thumbnails`）→ 现渲染。
/// 几百页的扫描书重开时，侧边栏直接吃磁盘缓存，不用把每页重新解一遍。
///
/// 还有一个不起眼但重要的改动：渲染用的是**自己加载的离屏 `PDFDocument`**，
/// 不再去碰正在显示的那一份。`PDFDocument` 不是线程安全的，后台渲染和前台
/// 滚动共享同一份页对象时既会抢锁变慢，严重时还会让 CoreGraphics 重入崩溃。
public final class ThumbnailProvider {
    public static let shared = ThumbnailProvider()
    private init() {}

    private let queue = DispatchQueue(label: "com.lumora.thumbnails", qos: .utility)
    private let lock = NSLock()
    private var cache: [String: PlatformImage] = [:]
    private var order: [String] = []
    /// 按物理内存自适应：小内存机器少缓点，大内存机器多留点，避免反复解码。
    private let capacity: Int = {
        let mem = ProcessInfo.processInfo.physicalMemory
        switch mem {
        case ..<8_000_000_000:   return 150   // 8 GB 以下
        case 8_000_000_000..<16_000_000_000: return 300
        default:                return 500   // 16 GB 以上
        }
    }()
    /// 磁盘缓存总量上限，超出后按「最旧修改时间」删除。
    private let maxDiskBytes: Int64 = 150 * 1024 * 1024  // 150 MB
    /// 磁盘文件数上限。
    private let maxDiskFiles = 2000

    /// 后台队列独占：离屏文档只在这个串行队列上访问，和主线程零共享。
    private var offscreenDocs: [String: PDFDocument] = [:]
    /// path → 「文档指纹」（size + mtime），文件变了缓存自动失效。
    private var fingerprintCache: [String: String] = [:]

    private func key(_ page: Int, _ size: CGSize) -> String {
        "\(page)-\(Int(size.width))x\(Int(size.height))"
    }
    public func cached(_ page: Int, size: CGSize) -> PlatformImage? {
        lock.lock(); defer { lock.unlock() }
        return cache[key(page, size)]
    }

    /// Fetch a thumbnail asynchronously; completion is delivered on the main queue.
    public func image(page: Int, size: CGSize, document: PDFDocument?,
                      completion: @escaping (PlatformImage?) -> Void) {
        if let hit = cached(page, size: size) {
            completion(hit)
            return
        }
        let memoryKey = key(page, size)
        queue.async {
            // ① 磁盘缓存（上次打开留下的）
            if let onDisk = self.loadFromDisk(page: page, size: size, document: document) {
                self.store(memoryKey, onDisk)
                DispatchQueue.main.async { completion(onDisk) }
                return
            }
            // ② 现渲染
            guard let pageObj = self.offscreenPage(page, document: document) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let img = pageObj.thumbnail(of: size, for: .mediaBox)
            self.store(memoryKey, img)
            self.saveToDisk(img, page: page, size: size, document: document)
            DispatchQueue.main.async { completion(img) }
        }
    }

    /// Warm the cache for a set of pages (e.g. current ± a window).
    public func prefetch(pages: [Int], size: CGSize, document: PDFDocument?) {
        let memoryKey = { (page: Int) in self.key(page, size) }
        for page in pages {
            guard cached(page, size: size) == nil else { continue }
            queue.async {
                if let onDisk = self.loadFromDisk(page: page, size: size, document: document) {
                    self.store(memoryKey(page), onDisk)
                    return
                }
                guard let pageObj = self.offscreenPage(page, document: document) else { return }
                let img = pageObj.thumbnail(of: size, for: .mediaBox)
                self.store(memoryKey(page), img)
                self.saveToDisk(img, page: page, size: size, document: document)
            }
        }
    }

    public func clear() {
        lock.lock()
        cache.removeAll(); order.removeAll()
        lock.unlock()
        queue.async {
            self.offscreenDocs.removeAll()
            self.fingerprintCache.removeAll()
        }
    }

    // MARK: - 离屏文档

    private func offscreenPage(_ page: Int, document: PDFDocument?) -> PDFPage? {
        guard let document else { return nil }
        if let url = document.documentURL {
            let path = url.path
            if let doc = offscreenDocs[path] {
                return doc.page(at: page - 1)
            }
            guard let doc = PDFDocument(url: url) else { return nil }
            offscreenDocs[path] = doc
            return doc.page(at: page - 1)
        }
        // 没有文件（示例文档 / 内存文档）：只能借用在屏文档，缩略图不以它为主。
        return document.page(at: page - 1)
    }

    // MARK: - 磁盘缓存

    /// 磁盘缓存目录（供测试断言与手动清理）。
    public var diskCacheDirectory: URL { diskDir }

    private var diskDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Lumora/Thumbnails", isDirectory: true)
    }

    /// 文档指纹：文件被替换/修改后旧缩略图自然失效。
    private func fingerprint(for document: PDFDocument?) -> String? {
        guard let url = document?.documentURL else { return nil }
        let path = url.path
        if let hit = fingerprintCache[path] { return hit }
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let seed = "\(path)|\(size)|\(Int(mtime))"
        let hash = Self.fnvHex(seed)
        fingerprintCache[path] = hash
        return hash
    }

    private func diskURL(page: Int, size: CGSize, document: PDFDocument?) -> URL? {
        guard let fp = fingerprint(for: document) else { return nil }
        let name = "\(fp)-\(page)-\(Int(size.width))x\(Int(size.height)).png"
        return diskDir.appendingPathComponent(name)
    }

    private func loadFromDisk(page: Int, size: CGSize, document: PDFDocument?) -> PlatformImage? {
        guard let file = diskURL(page: page, size: size, document: document),
              let data = try? Data(contentsOf: file),
              let image = ImageDecodeCache.shared.image(id: file.lastPathComponent,
                                                        data: data, maxPixel: nil)
        else { return nil }
        return image
    }

    private func saveToDisk(_ image: PlatformImage, page: Int, size: CGSize, document: PDFDocument?) {
        guard let file = diskURL(page: page, size: size, document: document) else { return }
        #if canImport(AppKit)
        var proposed = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        #else
        guard let png = image.pngData() else { return }
        #endif
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
        try? png.write(to: file)
        enforceDiskLimit()
    }

    /// 超出磁盘上限时，按「最旧修改时间」删除最旧的缩略图。
    private func enforceDiskLimit() {
        guard let files = try? FileManager.default.contentsOfDirectory(
                at: diskDir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
        else { return }
        var total: Int64 = 0
        var items: [(url: URL, date: Date, size: Int64)] = []
        for url in files where url.pathExtension == "png" {
            let res = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(res?.fileSize ?? 0)
            let date = res?.contentModificationDate ?? .distantPast
            total += size
            items.append((url, date, size))
        }
        guard total > maxDiskBytes || items.count > maxDiskFiles else { return }
        items.sort { $0.date < $1.date }
        for item in items {
            if total <= maxDiskBytes && items.count <= maxDiskFiles { break }
            try? FileManager.default.removeItem(at: item.url)
            total -= item.size
        }
    }

    private static func fnvHex(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    // MARK: - 内存 LRU

    private func store(_ k: String, _ image: PlatformImage) {
        lock.lock()
        if cache[k] == nil { order.append(k) }
        cache[k] = image
        let overflow = order.count - capacity
        if overflow > 0 {
            let dropped = Array(order[0..<overflow])
            order.removeSubrange(0..<overflow)
            for key in dropped { cache[key] = nil }
        }
        lock.unlock()
    }
}
