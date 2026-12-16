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

    /// OCR every page that is not already cached. `onPage` fires (in order) as
    /// each page finishes so the UI can search progressively; `isCancelled` is
    /// polled between pages. Returns the merged page→text map.
    ///
    /// Loads its **own** `PDFDocument` from `url` so background OCR never shares
    /// page/CGPDF objects with the on-screen `PDFView` (which triggers a
    /// recursive `os_unfair_lock` crash in CoreGraphics).
    @discardableResult
    public func index(url: URL,
                      existing: [Int: String],
                      isCancelled: @escaping () -> Bool,
                      onPage: @escaping (Int, String) -> Void,
                      progress: @escaping (Double) -> Void) -> [Int: String] {
        var map = existing
        guard let document = PDFDocument(url: url) else { return map }
        let total = max(1, document.pageCount)
        var newly = 0
        for i in 0..<document.pageCount {
            if isCancelled() { break }
            if map[i] != nil { progress(Double(i + 1) / Double(total)); continue }
            guard let page = document.page(at: i),
                  let cg = Self.render(page) else {
                progress(Double(i + 1) / Double(total)); continue
            }
            let text = Self.recognizeText(cg)
            map[i] = text
            onPage(i, text)
            newly += 1
            // Persist every few pages so a long book survives a quit/crash.
            if newly % 8 == 0 { saveCache(map, for: url) }
            progress(Double(i + 1) / Double(total))
        }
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
