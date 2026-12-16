import Foundation
import PDFKit
import Vision
import CoreGraphics

/// Real (non-simulated) OCR for **scanned** PDFs.
///
/// Scans the leading pages until the table-of-contents is found, then parses
/// "(title … page)" rows into a hierarchical outline. Two things make the
/// result accurate on real scans:
///
///  1. A generous scan window (`maxDirectoryPages`) because front matter
///     (cover / 序 / 前言) can push 目录 well past page 10.
///  2. **Multi-anchor page-offset calibration**: the content pages right after
///     the TOC are OCR'd and several chapter/section titles are located, so the
///     printed-page → PDF-page offset is voted on instead of guessed.
///
/// Electronic (text-layer) PDFs never call this — their outline comes straight
/// from `PDFDocument.outlineRoot`.
public final class OCRService {
    public static let shared = OCRService()
    private init() {}

    /// Safety cap so we never OCR the whole book looking for a TOC. Front matter
    /// can be long, so this is deliberately larger than the old value (12).
    public static let maxDirectoryPages = 40

    /// OCR results are cached here so `OCRTextService` indexing and outline
    /// scanning don't repeat work.
    public static func render(_ page: PDFPage) -> CGImage? { OCRTextService.render(page) }

    /// Scan a document and produce a hierarchical outline from its TOC pages.
    ///
    /// Loads its **own** `PDFDocument` from `pdfURL` so the background OCR work
    /// never shares page/CGPDF objects with the on-screen `PDFView` (concurrent
    /// access crashes CoreGraphics with a recursive `os_unfair_lock`).
    public func extractScannedOutline(pdfURL: URL,
                                      maxPages: Int? = nil,
                                      progress: @escaping (Double) -> Void,
                                      partial: (([OutlineItem]) -> Void)? = nil,
                                      onPageText: ((Int, String) -> Void)? = nil,
                                      completion: @escaping ([OutlineItem]?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            guard let document = PDFDocument(url: pdfURL) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let limit = maxPages.map { max(1, min($0, document.pageCount)) }
                ?? min(Self.maxDirectoryPages, document.pageCount)
            var entries: [DirectoryEntry] = []
            var pageLines: [Int: [String]] = [:]   // 1-based pdf page → rows
            var sawDirectory = false
            var stop = false

            for pdfIndex in 0..<limit {
                if stop { break }
                guard let page = document.page(at: pdfIndex),
                      let cg = Self.render(page) else {
                    DispatchQueue.main.async { progress(Double(pdfIndex + 1) / Double(limit)) }
                    continue
                }
                let rows = OCRTextService.rows(from: OCRTextService.pieces(cg))
                let lines = rows.map { $0.map(\.text).joined(separator: " ") }
                pageLines[pdfIndex + 1] = lines
                onPageText?(pdfIndex, lines.joined(separator: "\n"))

                if Self.isDirectoryPage(lines) {
                    sawDirectory = true
                    if let pageEntries = Self.parseDirectoryLines(lines, pdfPage: pdfIndex + 1) {
                        entries.append(contentsOf: pageEntries)
                    }
                } else if sawDirectory {
                    // The TOC ended — stop, don't OCR the rest of the book.
                    stop = true
                }

                DispatchQueue.main.async { progress(Double(pdfIndex + 1) / Double(limit)) }

                if let partial, sawDirectory, !entries.isEmpty {
                    let filled = Self.fillUnknownPages(entries, pageLines: pageLines)
                    let preview = Self.buildOutlineTree(
                        entries: filled,
                        offset: Self.computeOffset(from: filled))
                    DispatchQueue.main.async { partial(preview) }
                }
            }

            guard !entries.isEmpty else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            let lastTocPdf = entries.map(\.pdfPage).max() ?? 0
            let offset = Self.calibrateOffset(document: document, entries: entries, lastTocPdf: lastTocPdf)
            let resolved = Self.resolveEntries(entries, pageLines: pageLines, offset: offset, lastTocPdf: lastTocPdf)
            let localTree = Self.buildOutlineTree(entries: resolved, offset: offset)

            Task { @MainActor in
                let structured = await AIService.shared.organizeScannedOutline(
                    entries: resolved.map { (title: $0.title, printedPage: $0.printedPage) }
                )
                let finalItems: [OutlineItem]
                if let deepSeekTree = Self.parseDeepSeekTree(structured),
                   Self.nodeCount(deepSeekTree) >= max(1, Int(Double(resolved.count) * 0.8)) {
                    finalItems = Self.mergeDeepSeekOutline(localTree, deepSeek: deepSeekTree, offset: offset)
                } else {
                    finalItems = localTree
                }
                let clamped = Self.clampTree(finalItems, maxPage: document.pageCount)
                completion(clamped.isEmpty ? nil : clamped)
            }
        }
    }

    // MARK: - Data

    public struct DirectoryEntry {
        public let title: String            // cleaned title text
        public let printedPage: Int         // page number printed in the book
        public let pdfPage: Int             // 1-based PDF page this line was found on
        public init(title: String, printedPage: Int, pdfPage: Int) {
            self.title = title; self.printedPage = printedPage; self.pdfPage = pdfPage
        }
    }

    // MARK: - Digits / punctuation helpers

    /// Map full-width digits (０-９) to ASCII so page numbers parse regardless of
    /// the font the scan used.
    static func asciiDigits(_ s: String) -> String {
        String(s.map { ch in
            guard let scalar = ch.unicodeScalars.first,
                  (0xFF10...0xFF19).contains(scalar.value),
                  let ascii = UnicodeScalar(scalar.value - 0xFF10 + 0x30) else { return ch }
            return Character(ascii)
        })
    }

    // MARK: - TOC page detection

    /// Decide whether a page looks like a table-of-contents page.
    ///
    /// Uses a strict "section-numbered heading" signal (第一章 / 1.1 …) instead
    /// of counting arbitrary CJK lines — otherwise every prose page of a book is
    /// misdetected as a TOC (a real bug in the previous heuristic).
    static func isDirectoryPage(_ lines: [String]) -> Bool {
        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmpty.isEmpty else { return false }
        let compact = nonEmpty.joined().replacingOccurrences(of: " ", with: "")
        let lower = compact.lowercased()

        // Reject copyright / colophon / publishing-info pages: they contain many
        // lines that *end with a number* and were previously misread as a TOC.
        let colophonMarkers = ["统一书号", "印数", "印张", "字数", "定价", "开本",
                               "印刷", "发行", "isbn", "责任编辑", "版权所有", "出版社"]
        if colophonMarkers.contains(where: { lower.contains($0) }) { return false }

        if lower.contains("目录") || lower.contains("目次") || lower.contains("contents") {
            return true
        }
        let headingRows = nonEmpty.filter { Self.isTocHeading($0) }.count
        let ratio = Double(headingRows) / Double(nonEmpty.count)
        return headingRows >= 4 && ratio >= 0.45
    }

    /// A row that looks like a TOC heading: chapter/section numbering or one of
    /// the conventional unnumbered headings.
    static func isTocHeading(_ line: String) -> Bool {
        let cleaned = Self.cleanTitle(line)
        guard cleaned.count >= 2 else { return false }
        let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
        return Self.sectionRegex.contains { $0.firstMatch(in: cleaned, range: range) != nil }
    }

    /// A "strong" heading can stand as an entry even without a page number.
    static func isStrongHeading(_ title: String) -> Bool {
        Self.isTocHeading(title)
    }

    // MARK: - Entry parsing

    /// Split a TOC line into `(title, printedPage)`, stripping dot leaders.
    static func splitEntry(_ line: String) -> (title: String, page: Int)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return nil }
        guard let page = Self.trailingPageNumber(trimmed),
              (1...2000).contains(page) else { return nil }
        var title = Self.asciiDigits(trimmed)
            .replacingOccurrences(of: "\\s*\\d+\\s*$", with: "", options: .regularExpression)
        title = Self.cleanTitle(title)
        guard title.count >= 2 else { return nil }
        return (title, page)
    }

    /// Heading-like check: has CJK characters or a recognizable section number.
    static func isHeadingLike(_ title: String) -> Bool {
        guard title.count >= 2 else { return false }
        let cjk = title.unicodeScalars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }.count
        let hasSectionNumber = Self.sectionRegex.contains { regex in
            regex.firstMatch(in: title, range: NSRange(title.startIndex..<title.endIndex, in: title)) != nil
        }
        return cjk >= 1 || hasSectionNumber
    }

    /// Strip trailing dot leaders / bullets / punctuation from a heading.
    static func cleanTitle(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: "[\\s\\.·…_•\\-—–：:，,．⋯。]+$", with: "",
                                   options: .regularExpression)
        s = s.replacingOccurrences(of: "　", with: " ")
        // Stray colon token between words ("第十五章 ：噪声…" → "第十五章 噪声…").
        s = s.replacingOccurrences(of: "\\s+[：:]\\s*", with: " ", options: .regularExpression)
        // Collapse doubled dots and space-separated section numbering.
        s = s.replacingOccurrences(of: "(\\.)\\s*\\1+", with: ".", options: .regularExpression)
        s = s.replacingOccurrences(of: "(\\d)\\.\\s+(\\d)", with: "$1.$2", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A line that looks like a TOC entry (title + trailing page number).
    static func isDirectoryEntry(_ line: String) -> Bool {
        guard let (title, _) = Self.splitEntry(line) else { return false }
        return Self.isHeadingLike(title)
    }

    /// Trailing integer at end of string (full-width digits normalized).
    private static func trailingPageNumber(_ s: String) -> Int? {
        let cleaned = Self.asciiDigits(s).trimmingCharacters(in: .whitespaces)
        var i = cleaned.endIndex
        var digits = ""
        while i > cleaned.startIndex {
            let prev = cleaned.index(before: i)
            let c = cleaned[prev]
            if c.isNumber { digits.insert(c, at: digits.startIndex); i = prev }
            else { break }
        }
        guard !digits.isEmpty, let page = Int(digits) else { return nil }
        return page
    }

    /// True when the whole line is just a page number (possibly full-width).
    private static func numberOnly(_ s: String) -> Int? {
        let t = Self.asciiDigits(s).trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 4, t.allSatisfy({ $0.isNumber }) else { return nil }
        return Int(t)
    }

    /// Section-number regexes used to identify heading-like titles.
    private static let sectionRegex: [NSRegularExpression] = [
        "^第\\s*[0-9一二三四五六七八九十百零〇]+\\s*[章篇部编]",
        "^第\\s*[0-9一二三四五六七八九十百零〇]+\\s*节",
        "^[0-9]{1,2}(\\.[0-9]{1,2}){0,3}\\s*[\\p{Han}A-Za-z]",
        "^(附录|前言|序言|序|引言|结语|后记|参考文献|致谢|索引)"
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// Parse "(title) …. (page)" entries out of one page's OCR rows.
    ///
    /// Handles both layouts Vision produces:
    ///   - `"第一章 绪论 …. 5"`   (title + page on one row)
    ///   - `"第一章 绪论"` + `"5"`   (page number on its own row)
    ///
    /// Number-less headings are kept as entries (printedPage = 0) when a later
    /// strong heading follows, so a wrapped title is not silently dropped.
    static func parseDirectoryLines(_ lines: [String], pdfPage: Int) -> [DirectoryEntry]? {
        var result: [DirectoryEntry] = []
        var pendingTitle: String?
        var pendingStrong = false

        func flushPending() {
            if let t = pendingTitle, pendingStrong {
                result.append(DirectoryEntry(title: t, printedPage: 0, pdfPage: pdfPage))
            }
            pendingTitle = nil
            pendingStrong = false
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let compact = trimmed.replacingOccurrences(of: " ", with: "")
            if compact.contains("目录") || trimmed.lowercased().contains("contents") { continue }

            // Row that is only a page number → attaches to the pending title.
            if let page = numberOnly(trimmed) {
                if let title = pendingTitle, (1...2000).contains(page) {
                    result.append(DirectoryEntry(title: title, printedPage: page, pdfPage: pdfPage))
                }
                pendingTitle = nil
                pendingStrong = false
                continue
            }

            // Full row: title + page number.
            if let (title, page) = Self.splitEntry(trimmed), Self.isHeadingLike(title) {
                flushPending()
                result.append(DirectoryEntry(title: title, printedPage: page, pdfPage: pdfPage))
                continue
            }

            // Heading without a number yet (number may come on the next row).
            let cleaned = Self.cleanTitle(trimmed)
            if Self.isHeadingLike(cleaned) {
                flushPending()
                pendingTitle = cleaned
                pendingStrong = Self.isStrongHeading(cleaned)
            }
        }
        return result.isEmpty ? nil : result
    }

    // MARK: - Unknown-page resolution

    /// Resolve entries with `printedPage == 0` (titles whose page number OCR
    /// dropped, or front-matter headings). Front-matter titles are located in the
    /// already-OCR'd page text; the rest are linearly interpolated between
    /// known neighbours.
    static func resolveEntries(_ entries: [DirectoryEntry],
                               pageLines: [Int: [String]],
                               offset: Int,
                               lastTocPdf: Int) -> [DirectoryEntry] {
        // Only search pages strictly BEFORE the first TOC page for front-matter
        // headings (序/前言). Searching TOC pages themselves would wrongly match
        // every TOC line against its own TOC page.
        let firstTocPage = entries.map(\.pdfPage).min() ?? 1
        var out: [DirectoryEntry] = []
        for (i, entry) in entries.enumerated() {
            if entry.printedPage > 0 { out.append(entry); continue }

            // (a) front matter: find the page (before the TOC) whose text has it.
            let key = Self.titleKey(entry.title)
            var resolvedPage = 0
            if key.count >= 2, firstTocPage > 1 {
                for p in 1..<firstTocPage {
                    let rows = pageLines[p] ?? []
                    if Self.pageContains(rows, key: key) { resolvedPage = p; break }
                }
            }
            if resolvedPage > 0 {
                out.append(DirectoryEntry(title: entry.title,
                                          printedPage: resolvedPage - offset,
                                          pdfPage: entry.pdfPage))
                continue
            }

            // (b) interpolate between nearest known neighbours.
            let prev = entries[..<i].last(where: { $0.printedPage > 0 })
            let next = entries[(i + 1)...].first(where: { $0.printedPage > 0 })
            let guess: Int
            switch (prev, next) {
            case let (p?, n?):
                let span = max(1, n.printedPage - p.printedPage)
                guess = p.printedPage + span / 2
            case let (p?, nil): guess = p.printedPage
            case let (nil, n?): guess = n.printedPage
            case (nil, nil): guess = 1
            }
            out.append(DirectoryEntry(title: entry.title, printedPage: guess, pdfPage: entry.pdfPage))
        }
        return Self.dedupe(out)
    }

    /// Drop exact/consecutive duplicate titles (OCR often re-reads a heading).
    static func dedupe(_ entries: [DirectoryEntry]) -> [DirectoryEntry] {
        var out: [DirectoryEntry] = []
        var seen = Set<String>()
        for e in entries {
            let key = e.title.replacingOccurrences(of: "\\s", with: "", options: .regularExpression)
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append(e)
        }
        return out
    }

    /// Back-compat name used by the partial-preview path: resolve unknowns
    /// without an offset (front matter falls back to page 1).
    static func fillUnknownPages(_ entries: [DirectoryEntry], pageLines: [Int: [String]]) -> [DirectoryEntry] {
        var out: [DirectoryEntry] = []
        for (i, entry) in entries.enumerated() {
            if entry.printedPage > 0 { out.append(entry); continue }
            let prev = entries[..<i].last(where: { $0.printedPage > 0 })
            let next = entries[(i + 1)...].first(where: { $0.printedPage > 0 })
            let guess: Int
            switch (prev, next) {
            case let (p?, n?): guess = p.printedPage + max(1, n.printedPage - p.printedPage) / 2
            case let (p?, nil): guess = p.printedPage
            case let (nil, n?): guess = n.printedPage
            case (nil, nil): guess = 1
            }
            out.append(DirectoryEntry(title: entry.title, printedPage: guess, pdfPage: entry.pdfPage))
        }
        return out
    }

    /// First few CJK characters of a title (stable search key for matching).
    static func titleKey(_ title: String) -> String {
        let noSpace = title.replacingOccurrences(of: "\\s", with: "", options: .regularExpression)
        let cjk = String(noSpace.filter { ch in
            ch.unicodeScalars.first.map { (0x4E00...0x9FFF).contains($0.value) } ?? false
        })
        if cjk.count >= 3 { return String(cjk.prefix(6)) }
        return String(noSpace.prefix(6))
    }

    private static func pageContains(_ rows: [String], key: String) -> Bool {
        let joined = rows.joined().replacingOccurrences(of: "\\s", with: "", options: .regularExpression)
        return joined.contains(key)
    }

    // MARK: - Page offset (printed page -> real PDF page)

    /// Offset to add to a printed page number to obtain the real PDF page.
    /// Computed from the last TOC page: realPageOfFirstContent - minPrintedPage.
    static func computeOffset(from entries: [DirectoryEntry]) -> Int {
        let printed = entries.map(\.printedPage).filter { $0 > 0 }
        guard let minPrinted = printed.min() else { return 0 }
        let lastTocPdf = entries.map(\.pdfPage).max() ?? 1
        let firstContentPdf = lastTocPdf + 1
        return firstContentPdf - minPrinted
    }

    /// **Multi-anchor** offset: OCR the content pages right after the TOC and
    /// locate several early titles; each hit yields `pdfPage - printedPage`.
    /// The most common value wins (ties resolved against the simple estimate).
    static func calibrateOffset(document: PDFDocument,
                                entries: [DirectoryEntry],
                                lastTocPdf: Int) -> Int {
        let fallback = Self.computeOffset(from: entries)
        let known = entries.filter { $0.printedPage > 0 }
            .sorted { $0.printedPage < $1.printedPage }
        guard !known.isEmpty, lastTocPdf > 0 else { return fallback }

        let scanFrom = lastTocPdf + 1
        let scanTo = min(document.pageCount, lastTocPdf + 16)
        guard scanFrom <= scanTo else { return fallback }

        var pageKeys: [(page: Int, text: String)] = []
        for p in scanFrom...scanTo {
            guard let page = document.page(at: p - 1), let cg = Self.render(page) else { continue }
            let text = OCRTextService.recognizeText(cg)
                .replacingOccurrences(of: "\\s", with: "", options: .regularExpression)
            pageKeys.append((p, text))
        }
        guard !pageKeys.isEmpty else { return fallback }

        var votes: [Int: Int] = [:]
        for entry in known.prefix(20) {
            let key = Self.titleKey(entry.title)
            guard key.count >= 3 else { continue }
            for (p, text) in pageKeys where text.contains(key) {
                votes[p - entry.printedPage, default: 0] += 1
                break
            }
        }
        guard !votes.isEmpty else { return fallback }
        let best = votes.sorted { a, b in
            a.value != b.value ? a.value > b.value : abs(a.key - fallback) < abs(b.key - fallback)
        }.first!
        return best.key
    }

    // MARK: - Hierarchy building

    private static let numberedRegex = try? NSRegularExpression(pattern: "^(\\d+)(?:\\.(\\d+))?(?:\\.(\\d+))?")
    private static let chineseChapterRegex = try? NSRegularExpression(pattern: "^第\\s*([0-9一二三四五六七八九十百零〇]+)\\s*章")
    private static let chineseSectionRegex = try? NSRegularExpression(pattern: "^第\\s*([0-9一二三四五六七八九十百零〇]+)\\s*节")

    /// Depth of an entry: 章 = 0, 节 = 1, 小节 = 2, plain = inherit previous (0 if first).
    static func depthOf(_ title: String, previousDepth: Int) -> Int {
        let range = NSRange(title.startIndex..<title.endIndex, in: title)
        if numberedRegex?.firstMatch(in: title, range: range) != nil {
            let dots = title.filter { $0 == "." }.count
            return min(dots, 2)
        }
        if chineseChapterRegex?.firstMatch(in: title, range: range) != nil { return 0 }
        if chineseSectionRegex?.firstMatch(in: title, range: range) != nil { return 1 }
        return previousDepth
    }

    static func buildOutlineTree(entries: [DirectoryEntry], offset: Int) -> [OutlineItem] {
        guard !entries.isEmpty else { return [] }
        var depths: [Int] = []
        var nodes: [OutlineItem] = []
        var previousDepth = 0
        for (index, entry) in entries.enumerated() {
            let depth = Self.depthOf(entry.title, previousDepth: previousDepth)
            previousDepth = depth
            depths.append(depth)
            nodes.append(OutlineItem(id: "ocr-\(entry.pdfPage)-\(index)",
                                     title: entry.title,
                                     level: depth,
                                     pageNumber: max(1, entry.printedPage + offset),
                                     hasBookmark: false, hasNote: false))
        }
        var parentIndex: [Int] = Array(repeating: -1, count: nodes.count)
        var lastAtDepth: [Int: Int] = [:]
        for i in nodes.indices {
            let d = depths[i]
            parentIndex[i] = (d == 0) ? -1 : (lastAtDepth[d - 1] ?? -1)
            lastAtDepth[d] = i
        }
        var childIndices: [Int: [Int]] = [:]
        for i in nodes.indices {
            let p = parentIndex[i]
            if p >= 0 { childIndices[p, default: []].append(i) }
        }
        func buildSubtree(rootIndex: Int) -> OutlineItem {
            var node = nodes[rootIndex]
            node.children = childIndices[rootIndex]?.map { buildSubtree(rootIndex: $0) } ?? []
            return node
        }
        return nodes.indices
            .filter { parentIndex[$0] == -1 }
            .map { buildSubtree(rootIndex: $0) }
    }

    // MARK: - DeepSeek hierarchy

    private static func parseDeepSeekTree(_ json: [[String: Any]]?) -> [DeepSeekNode]? {
        guard let json else { return nil }
        return json.compactMap { Self.node(from: $0) }
    }

    private static func node(from dict: [String: Any]) -> DeepSeekNode? {
        guard let title = dict["title"] as? String, !title.isEmpty else { return nil }
        let page = (dict["page"] as? Int) ?? 0
        let children = (dict["children"] as? [[String: Any]])?
            .compactMap { Self.node(from: $0) } ?? []
        return DeepSeekNode(title: title, page: page, children: children)
    }

    private static func mergeDeepSeekOutline(_ local: [OutlineItem],
                                             deepSeek: [DeepSeekNode],
                                             offset: Int) -> [OutlineItem] {
        var localByTitle: [String: Int] = [:]
        for item in local.flatMap({ $0.flattened() }) {
            localByTitle[item.title] = item.pageNumber
        }
        func build(from nodes: [DeepSeekNode], depth: Int) -> [OutlineItem] {
            nodes.map { node in
                let printed = node.page > 0 ? node.page : (localByTitle[node.title] ?? 1)
                let realPage = max(1, printed + offset)
                var children: [OutlineItem] = []
                if !node.children.isEmpty {
                    children = build(from: node.children, depth: depth + 1)
                }
                return OutlineItem(id: "ocr-ds-\(node.title)-\(realPage)",
                                   title: node.title,
                                   level: depth,
                                   pageNumber: realPage,
                                   hasBookmark: false, hasNote: false,
                                   children: children)
            }
        }
        return build(from: deepSeek, depth: 0)
    }

    private final class DeepSeekNode {
        let title: String
        let page: Int
        let children: [DeepSeekNode]
        init(title: String, page: Int, children: [DeepSeekNode]) {
            self.title = title; self.page = page; self.children = children
        }
    }

    private static func nodeCount(_ nodes: [DeepSeekNode]) -> Int {
        nodes.reduce(0) { $0 + 1 + nodeCount($1.children) }
    }

    static func clampTree(_ items: [OutlineItem], maxPage: Int) -> [OutlineItem] {
        guard maxPage > 0 else { return items }
        return items.map { item in
            var copy = item
            copy.pageNumber = max(1, min(item.pageNumber, maxPage))
            copy.children = clampTree(item.children, maxPage: maxPage)
            return copy
        }
    }

    // MARK: - Debug

    /// Diagnostic: dump recognized lines for the first `maxPages` pages.
    public func debugLines(document: PDFDocument, fromPage: Int = 0, maxPages: Int) -> [Int: [String]] {
        var out: [Int: [String]] = [:]
        let start = max(0, fromPage)
        let end = max(start, min(document.pageCount, start + maxPages))
        for i in start..<end {
            guard let page = document.page(at: i), let cg = Self.render(page) else { continue }
            let rows = OCRTextService.rows(from: OCRTextService.pieces(cg))
            out[i + 1] = rows.map { $0.map(\.text).joined(separator: " ") }
        }
        return out
    }
}
