import Foundation
import PDFKit
import CoreGraphics

/// Renders page thumbnails on a background serial queue with an in-memory
/// cache, so the sidebar never blocks the main thread. Callers can also
/// prefetch pages near the current one for "nearest-first" smoothness.
public final class ThumbnailProvider {
    public static let shared = ThumbnailProvider()
    private init() {}

    private let queue = DispatchQueue(label: "com.lumora.thumbnails", qos: .utility)
    private let lock = NSLock()
    private var cache: [String: PlatformImage] = [:]
    private var order: [String] = []
    private let capacity = 500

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
        queue.async {
            guard let doc = document, let pageObj = doc.page(at: page - 1) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let img = pageObj.thumbnail(of: size, for: .mediaBox)
            self.store(self.key(page, size), img)
            DispatchQueue.main.async { completion(img) }
        }
    }

    /// Warm the cache for a set of pages (e.g. current ± a window).
    public func prefetch(pages: [Int], size: CGSize, document: PDFDocument?) {
        guard let doc = document else { return }
        for page in pages {
            guard cached(page, size: size) == nil else { continue }
            queue.async {
                guard let pageObj = doc.page(at: page - 1) else { return }
                let img = pageObj.thumbnail(of: size, for: .mediaBox)
                self.store(self.key(page, size), img)
            }
        }
    }

    public func clear() {
        lock.lock(); cache.removeAll(); order.removeAll(); lock.unlock()
    }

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
