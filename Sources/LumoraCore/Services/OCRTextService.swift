import Foundation
import PDFKit
import Vision
import CoreGraphics
#if canImport(AppKit)
import AppKit
#endif

/// Full-text OCR for **scanned** PDFs, so that a document with no text layer
/// (pure images) still becomes searchable.
///
/// - Rendering + Apple Vision recognition is shared with `OCRService`.
/// - Results are cached per page to disk (`~/Library/Caches/Lumora/OCR`), keyed
///   by path + size + modification date, so re-opening a book is instant.
/// - `search(...)` runs a case-insensitive substring match over the cached page
///   text and returns snippets — the OCR-time counterpart of PDFKit's
///   `findString` (which only sees a real text layer).
public final class OCRTextService {
    public static let shared = OCRTextService()
    private init() {}

    // MARK: - Rendering

    /// Render a page into a CGImage for recognition. Width ~2000px keeps small
    /// CJK glyphs legible while staying fast enough for whole-book indexing.
    public static func render(_ page: PDFPage, width: CGFloat = 2000) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0 else { return nil }
        let ratio = bounds.height / bounds.width
        let img = page.thumbnail(of: CGSize(width: width, height: width * ratio), for: .mediaBox)
        #if canImport(AppKit)
        var rect = NSRect(origin: .zero, size: img.size)
        return img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #elseif canImport(UIKit)
        return img.cgImage
        #endif
    }

    // MARK: - Recognition

    /// One recognized text piece with its normalized bounding box.
    public struct Piece {
        public let text: String
        public let box: CGRect
    }

    /// Raw Vision observations for an image (accurate level, zh-Hans + en).
    public static func pieces(_ image: CGImage) -> [Piece] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return [] }
        guard let results = request.results else { return [] }
        return results.compactMap { obs in
            guard let s = obs.topCandidates(1).first?.string,
                  !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return Piece(text: s, box: obs.boundingBox)
        }
    }

    /// Group pieces into visual rows (top → bottom), each row sorted left → right.
    public static func rows(from pieces: [Piece]) -> [[Piece]] {
        var rows: [[Piece]] = []
        for piece in pieces.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let idx = rows.firstIndex(where: { row in
                guard let anchor = row.first else { return false }
                let tolerance = max(anchor.box.height, piece.box.height) * 0.6
                return abs(anchor.box.midY - piece.box.midY) < tolerance
            }) {
                rows[idx].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    /// Recognize a page and join its rows into plain text lines.
    public static func recognizeText(_ image: CGImage) -> String {
        rows(from: pieces(image))
            .map { $0.map(\.text).joined(separator: " ") }
            .joined(separator: "\n")
    }

    // MARK: - Disk cache

    private var cacheDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Lumora/OCR", isDirectory: true)
    }

    /// Stable cache key from a document URL (path + size + mtime). PDFs opened
    /// from data (no URL) are not cached.
    public func cacheKey(for url: URL?) -> String? {
        guard let url else { return nil }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let seed = "\(url.path)|\(size)|\(Int(mtime))"
        return Self.fnvHex(seed)
    }

    public func loadCache(for url: URL?) -> [Int: String] {
        guard let key = cacheKey(for: url) else { return [:] }
        let file = cacheDir.appendingPathComponent("\(key).json")
        guard let data = try? Data(contentsOf: file),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        var out: [Int: String] = [:]
        for (k, v) in raw { if let i = Int(k) { out[i] = v } }
        return out
    }

    public func saveCache(_ map: [Int: String], for url: URL?) {
        guard let key = cacheKey(for: url) else { return }
        var raw: [String: String] = [:]
        for (i, v) in map { raw[String(i)] = v }
        guard let data = try? JSONEncoder().encode(raw) else { return }
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try? data.write(to: cacheDir.appendingPathComponent("\(key).json"))
    }

    private static func fnvHex(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    // MARK: - Whole-document indexing

    /// 全书 OCR 的并发度。
    ///
    /// 「渲染串行 + 识别并发」是这里的关键：`PDFDocument` 不是线程安全的，
    /// 多个线程同时碰同一份页对象会把 CoreGraphics 的锁重入搞崩（历史上真崩过），
    /// 但 Vision 的每个 `VNRecognizeTextRequest` 互相独立、可以放心并行——
    /// 于是把最贵的识别（约占单页耗时的 2/3）摊到多核和 GPU / ANE 上。
    ///
    /// 上限刻意压在 4：再高就是和前台渲染抢 GPU，用户会先感觉到掉帧。
    public static var ocrConcurrency: Int {
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let base = max(1, min(4, cores - 1))
        // 机身过热时退回串行，先把温度降下来再谈速度。
        switch ProcessInfo.processInfo.thermalState {
        case .serious, .critical: return 1
        default: return base
        }
    }

    /// OCR every page that is not already cached. `onPage` fires as each page
    /// finishes so the UI can search progressively; `isCancelled` is polled
    /// between pages. Returns the merged page→text map.
    ///
    /// `priorityPages`（0-based）会**最先**处理：用户打开书后马上能搜当前页、
    /// 目录附近的那几页，其余页在后台按顺序补齐——把「等全书 OCR 完才能用」
    /// 变成「当前页立刻可用」。
    ///
    /// Loads its **own** `PDFDocument` from `url` so background OCR never shares
    /// page/CGPDF objects with the on-screen `PDFView` (which triggers a
    /// recursive `os_unfair_lock` crash in CoreGraphics).
    @discardableResult
    public func index(url: URL,
                      existing: [Int: String],
                      priorityPages: [Int] = [],
                      isCancelled: @escaping () -> Bool,
                      onPage: @escaping (Int, String) -> Void,
                      progress: @escaping (Double) -> Void) -> [Int: String] {
        guard let document = PDFDocument(url: url) else { return existing }
        let pageCount = document.pageCount
        let total = max(1, pageCount)

        // 先把磁盘缓存并进来：调用方可能只传了内存里的一部分页文本，
        // 已缓存的页绝不能再花一次 OCR（重开一本书应当几乎是瞬时的）。
        var map = existing
        for (page, text) in loadCache(for: url) where !text.isEmpty && map[page] == nil {
            map[page] = text
        }

        // 处理顺序：先用户马上要看的那几页，再从头到尾补齐。
        var order: [Int] = []
        var seen = Set<Int>()
        for p in priorityPages where p >= 0 && p < pageCount && !seen.contains(p) {
            if map[p] != nil { continue }
            seen.insert(p); order.append(p)
        }
        for p in 0..<pageCount where !seen.contains(p) && map[p] == nil {
            order.append(p)
        }
        guard !order.isEmpty else {
            progress(1)
            return map
        }

        let lock = NSLock()
        var completed = map.count
        var sinceSave = 0

        let workers = Self.ocrConcurrency
        let ocrQueue = DispatchQueue(label: "lumora.ocr.recognize",
                                     qos: .utility, attributes: .concurrent)
        let gate = DispatchSemaphore(value: workers)
        let group = DispatchGroup()

        // 渲染留在当前线程串行做（PDFKit 只能在单线程上碰），识别丢给并发队列。
        for index in order {
            if isCancelled() { break }
            guard let page = document.page(at: index), let cg = Self.render(page) else {
                progress(Double(completed) / Double(total))
                continue
            }
            gate.wait()
            group.enter()
            ocrQueue.async {
                let text = Self.recognizeText(cg)
                lock.lock()
                map[index] = text
                completed += 1
                sinceSave += 1
                let save = sinceSave >= 16
                if save { sinceSave = 0 }
                let done = completed
                // 落盘用的是锁内快照：否则会和别的 worker 同时写 map。
                let snapshot = save ? map : [:]
                lock.unlock()

                onPage(index, text)
                progress(Double(done) / Double(total))
                // 长任务中途落盘，退出/崩溃后不必从头再来。
                if save { self.saveCache(snapshot, for: url) }
                gate.signal()
                group.leave()
            }
        }
        group.wait()

        saveCache(map, for: url)
        return map
    }

    // MARK: - Search

    /// Case-insensitive substring search across OCR'd pages. `textByPage` is
    /// keyed by 0-based page index; results use 1-based page numbers.
    public func search(_ query: String, in textByPage: [Int: String],
                       scope: SearchScope, currentPage: Int) -> [SearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 1 else { return [] }
        let lowered = q.lowercased()
        var results: [SearchResult] = []
        for (index, text) in textByPage.sorted(by: { $0.key < $1.key }) {
            let pageNumber = index + 1
            if scope == .currentPage, pageNumber != currentPage { continue }
            guard !text.isEmpty else { continue }
            let lower = text.lowercased()
            guard lower.contains(lowered) else { continue }
            results.append(SearchResult(pageNumber: pageNumber, snippet: Self.snippet(from: text, query: lowered)))
        }
        return results
    }

    /// A one-line snippet around the first occurrence of `query`.
    private static func snippet(from text: String, query: String) -> String {
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
        let lower = query.lowercased()
        for line in lines where line.lowercased().contains(lower) {
            var s = line.trimmingCharacters(in: .whitespaces)
            s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            if s.count > 120 { s = String(s.prefix(120)) + "…" }
            return s
        }
        return String(text.prefix(120))
    }
}
