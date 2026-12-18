import Foundation
import PDFKit
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Cross-platform PDF document service (PDFKit exists on iOS too).
/// Reads outline, detects scanned pages, renders thumbnails and runs search.
public final class PDFKitDocumentService {
    public var document: PDFDocument?
    public var pageCount: Int { document?.pageCount ?? 0 }

    public init() {}

    public func load(url: URL) -> Bool {
        guard let doc = PDFDocument(url: url) else { return false }
        document = doc
        return true
    }

    // MARK: Outline

    public func buildOutline() -> [OutlineItem] {
        guard let doc = document, let root = doc.outlineRoot else { return [] }
        func children(of outline: PDFOutline) -> [PDFOutline] {
            (0..<outline.numberOfChildren).compactMap { outline.child(at: $0) }
        }
        func pageIndex(of outline: PDFOutline) -> Int {
            if let page = outline.destination?.page {
                let idx = doc.index(for: page) + 1
                return idx > 0 ? idx : 1
            }
            return 1
        }
        func walk(_ kids: [PDFOutline], level: Int) -> [OutlineItem] {
            kids.map { kid in
                OutlineItem(id: "outline-\(kid.label ?? "")-\(pageIndex(of: kid))",
                            title: kid.label ?? "(无标题)",
                            level: level,
                            pageNumber: pageIndex(of: kid),
                            hasBookmark: false, hasNote: false,
                            children: walk(children(of: kid), level: level + 1))
            }
        }
        return walk(children(of: root), level: 0)
    }

    // MARK: Scanned detection

    public func isScanned() -> Bool {
        guard let doc = document, doc.pageCount > 0 else { return false }
        let sample = min(doc.pageCount, 3)
        var empty = 0
        for i in 0..<sample {
            guard let page = doc.page(at: i) else { continue }
            if (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count < 5 {
                empty += 1
            }
        }
        return Double(empty) / Double(sample) > 0.5
    }

    // MARK: Thumbnails

    public func thumbnailImage(pageNumber: Int, size: CGSize) -> PlatformImage? {
        guard let page = document?.page(at: pageNumber - 1) else { return nil }
        return page.thumbnail(of: size, for: .mediaBox)
    }

    // MARK: Annotation crop (quote thumbnail)

    /// Crop the page region covered by an ink annotation, as an image — used by
    /// the ChatGPT-style quote chip in the AI composer.
    public func annotationCropImage(_ annotation: Annotation,
                                    maxWidth: CGFloat = 460) -> PlatformImage? {
        guard let doc = document, let page = doc.page(at: annotation.pageNumber - 1),
              !annotation.strokes.isEmpty else { return nil }

        var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0
        for stroke in annotation.strokes {
            for p in stroke.points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
        }
        minX = min(minX, annotation.anchor.x); maxX = max(maxX, annotation.anchor.x)
        minY = min(minY, annotation.anchor.y); maxY = max(maxY, annotation.anchor.y)

        let pad = 0.02
        minX = max(0, minX - pad); minY = max(0, minY - pad)
        maxX = min(1, maxX + pad); maxY = min(1, maxY + pad)
        let normW = maxX - minX, normH = maxY - minY
        guard normW > 0.004, normH > 0.004 else { return nil }

        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0 else { return nil }
        let aspect = bounds.height / bounds.width
        let fullW: CGFloat = 1600
        let fullH = fullW * aspect
        let thumb = page.thumbnail(of: CGSize(width: fullW, height: fullH), for: .mediaBox)

        #if canImport(AppKit)
        var proposed = NSRect(origin: .zero, size: thumb.size)
        guard let cg = thumb.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return nil }
        let scaleX = CGFloat(cg.width) / fullW
        let scaleY = CGFloat(cg.height) / fullH
        #else
        guard let cg = thumb.cgImage else { return nil }
        let scaleX = CGFloat(cg.width) / fullW
        let scaleY = CGFloat(cg.height) / fullH
        #endif

        let cropRect = CGRect(x: CGFloat(minX) * fullW * scaleX,
                              y: CGFloat(minY) * fullH * scaleY,
                              width: CGFloat(normW) * fullW * scaleX,
                              height: CGFloat(normH) * fullH * scaleY).integral
        guard let cropped = cg.cropping(to: cropRect) else { return nil }

        #if canImport(AppKit)
        let out = NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
        #else
        let out = UIImage(cgImage: cropped)
        #endif
        // Downscale if wider than maxWidth (keeps the chip crisp but light).
        if out.size.width > maxWidth {
            let ratio = maxWidth / out.size.width
            let newSize = CGSize(width: maxWidth, height: out.size.height * ratio)
            #if canImport(AppKit)
            let scaled = NSImage(size: newSize)
            scaled.lockFocus()
            out.draw(in: NSRect(origin: .zero, size: newSize))
            scaled.unlockFocus()
            return scaled
            #else
            let renderer = UIGraphicsImageRenderer(size: newSize)
            return renderer.image { _ in out.draw(in: CGRect(origin: .zero, size: newSize)) }
            #endif
        }
        return out
    }

    // MARK: Annotation text (quote context)

    /// Text content under an ink annotation — the PDF text layer within the
    /// stroke bounds (falling back to the whole page). Used as the quoted
    /// context when the user asks the AI about a marked region.
    public func textUnderAnnotation(_ annotation: Annotation) -> String? {
        guard let doc = document, let page = doc.page(at: annotation.pageNumber - 1) else { return nil }
        let pageText = page.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !annotation.strokes.isEmpty else { return pageText }

        // Normalized (0…1, top-left) bounding box of the strokes + anchor.
        var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0
        for stroke in annotation.strokes {
            for p in stroke.points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
        }
        minX = min(minX, annotation.anchor.x); maxX = max(maxX, annotation.anchor.x)
        minY = min(minY, annotation.anchor.y); maxY = max(maxY, annotation.anchor.y)
        guard maxX > minX, maxY > minY else { return pageText }

        let pad = 0.02
        let nx0 = max(0, minX - pad), nx1 = min(1, maxX + pad)
        let ny0 = max(0, minY - pad), ny1 = min(1, maxY + pad)
        let bounds = page.bounds(for: .mediaBox)
        // Flip Y: normalized top-left → page coordinates (bottom-left origin).
        let rect = CGRect(x: nx0 * bounds.width,
                          y: (1 - ny1) * bounds.height,
                          width: (nx1 - nx0) * bounds.width,
                          height: (ny1 - ny0) * bounds.height)
        if let sel = page.selection(for: rect),
           let s = sel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           !s.isEmpty {
            return s
        }
        return pageText
    }

    /// Render the whole page as an image with the ink strokes drawn on top, so
    /// the quoted screenshot (shown in the AI composer and OCR'd for the model)
    /// visibly carries the user's marks.
    public func fullPageImageWithInk(pageNumber: Int, strokes: [Stroke],
                                     maxWidth: CGFloat = 1400) -> PlatformImage? {
        guard let doc = document, let page = doc.page(at: pageNumber - 1) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0 else { return nil }
        let aspect = bounds.height / bounds.width
        let w = maxWidth, h = w * aspect
        let thumb = page.thumbnail(of: CGSize(width: w, height: h), for: .mediaBox)

        #if canImport(AppKit)
        guard let cg = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return thumb }
        #elseif canImport(UIKit)
        guard let cg = thumb.cgImage else { return thumb }
        #endif
        let pxW = cg.width, pxH = cg.height
        guard pxW > 0, pxH > 0,
              let ctx = CGContext(data: nil, width: pxW, height: pxH,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return thumb
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: pxW, height: pxH))

        // Ink coordinates are normalized with a top-left origin; the bitmap's
        // origin is bottom-left, so flip Y while mapping to pixels.
        let lineScale = CGFloat(pxW) / max(w, 1)
        for stroke in strokes where stroke.points.count >= 2 {
            ctx.setStrokeColor(Self.cgColor(hex: stroke.colorHex))
            ctx.setLineWidth(CGFloat(stroke.lineWidth) * lineScale)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.beginPath()
            for (i, p) in stroke.points.enumerated() {
                let pt = CGPoint(x: CGFloat(p.x) * CGFloat(pxW),
                                 y: (1 - CGFloat(p.y)) * CGFloat(pxH))
                if i == 0 { ctx.move(to: pt) } else { ctx.addLine(to: pt) }
            }
            ctx.strokePath()
        }

        guard let out = ctx.makeImage() else { return thumb }
        #if canImport(AppKit)
        return NSImage(cgImage: out, size: NSSize(width: out.width, height: out.height))
        #elseif canImport(UIKit)
        return UIImage(cgImage: out)
        #endif
    }

    /// OCR an already-rendered `PlatformImage` (used for the whole-page quote).
    public func ocrImage(_ image: PlatformImage) -> String? {
        #if canImport(AppKit)
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        #elseif canImport(UIKit)
        guard let cg = image.cgImage else { return nil }
        #endif
        let text = OCRTextService.recognizeText(cg).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: - RAG chunk extraction

    /// Structure the whole book into retrievable chunks. Electronic PDFs use
    /// the text layer; pages without a text layer fall back to Vision OCR (so
    /// scanned pages, figure captions and formulas still enter the index).
    /// Loads its own `PDFDocument` from `url` to stay off the on-screen view.
    ///
    /// 扫描版教材的整本索引是打开后最重的一步（每页一次 2000px 渲染 + 整页 OCR）。
    /// 这里不再「边遍历边同步 OCR」，而是分三段：
    ///   ① 一遍扫过所有页：抽文本层、记录没有文本层的页（很快，纯 CPU 字符串）；
    ///   ② 把没有文本层的页交给 `OCRTextService.index`——渲染串行、识别并发，
    ///      并优先处理用户正在看的那几页；
    ///   ③ 再一遍组装 chunks。
    /// 这样全书 OCR 能吃到多核 + GPU/ANE，而且当前页先可用。
    public func extractChunks(url: URL,
                              priorityPages: [Int] = [],
                              onProgress: @escaping (Double) -> Void = { _ in },
                              isCancelled: @escaping () -> Bool = { false }) -> [PDFChunk] {
        guard let doc = PDFDocument(url: url) else { return [] }
        let total = max(1, doc.pageCount)
        let now = ISO8601DateFormatter().string(from: Date())

        var sectionByPage: [Int: String] = [:]
        if let root = doc.outlineRoot {
            func walk(_ o: PDFOutline, inherit: String) {
                for i in 0..<o.numberOfChildren {
                    guard let kid = o.child(at: i) else { continue }
                    let name = (kid.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = name.isEmpty ? inherit : name
                    if let dest = kid.destination, let p = dest.page {
                        sectionByPage[doc.index(for: p)] = title
                    }
                    walk(kid, inherit: title)
                }
            }
            walk(root, inherit: "")
        }

        // ① 文本层一遍过；顺手把需要 OCR 的页挑出来。
        // 扫描书先吃掉逐页 OCR 的磁盘缓存 —— 全文索引通常已经跑过一遍，
        // 复用之后 chunk 索引几乎是免费的，不会再重复识别同一页。
        var pageText: [Int: String] = [:]
        for (page, text) in OCRTextService.shared.loadCache(for: url) where !text.isEmpty {
            pageText[page] = text
        }
        var needsOCR: [Int] = []
        for i in 0..<doc.pageCount {
            if isCancelled() { break }
            guard let page = doc.page(at: i) else { continue }
            let text = page.string ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if pageText[i] == nil { needsOCR.append(i) }
            } else {
                pageText[i] = text
            }
        }
        // 让用户正在读的页排在最前面。
        let priority = priorityPages.filter { needsOCR.contains($0) }
        if !priority.isEmpty {
            needsOCR = priority + needsOCR.filter { !priority.contains($0) }
        }

        // ② 无文本层的页批量 OCR（并发识别，优先页先做）。
        if !needsOCR.isEmpty, !isCancelled() {
            let ocr = OCRTextService.shared.index(
                url: url, existing: [:], priorityPages: needsOCR,
                isCancelled: isCancelled,
                onPage: { page, text in pageText[page] = text },
                progress: { p in
                    // OCR 阶段占整体进度的大头（文本层一遍很快）。
                    onProgress(min(0.95, 0.15 + p * 0.8))
                })
            for (page, text) in ocr where !text.isEmpty { pageText[page] = text }
        }

        // ③ 组装 chunks。
        var chunks: [PDFChunk] = []
        var lastSection = ""
        for i in 0..<doc.pageCount {
            if isCancelled() { break }
            guard let page = doc.page(at: i) else {
                onProgress(Double(i + 1) / Double(total)); continue
            }
            if let s = sectionByPage[i], !s.isEmpty { lastSection = s }
            let section = lastSection.isEmpty ? "第 \(i + 1) 页" : lastSection

            let text = pageText[i] ?? page.string ?? ""
            for para in Self.paragraphs(from: text) {
                chunks.append(PDFChunk(pageNumber: i + 1, section: section,
                                       kind: .text, text: para, createdAt: now))
            }

            // Index embedded images/formulas by region ONLY (no pixels). GPT
            // Vision parses them lazily when a query/quote actually needs them.
            for region in imageRegions(for: page) {
                chunks.append(PDFChunk(pageNumber: i + 1, section: section,
                                       kind: .image,
                                       text: "〔图片/公式区域 · 第 \(i + 1) 页（待按需解析）〕",
                                       createdAt: now, region: region,
                                       visionParsed: false))
            }
            onProgress(0.95 + Double(i + 1) / Double(total) * 0.05)
        }
        return chunks
    }

    /// Split a page's raw text into ~400-char paragraph chunks (blank lines or
    /// length both terminate a chunk; very long lines are hard-wrapped). Very
    /// short fragments are discarded.
    static func paragraphs(from text: String, maxLen: Int = 400) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var out: [String] = []
        var buffer = ""
        func flush() {
            let t = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.count >= 12 { out.append(t) }
            buffer.removeAll(keepingCapacity: true)
        }
        func appendPiece(_ piece: String) {
            if !buffer.isEmpty, buffer.count + piece.count + 1 > maxLen { flush() }
            if !buffer.isEmpty { buffer += " " }
            buffer += piece
        }
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if line.count <= maxLen {
                appendPiece(line)
            } else {
                // Hard-wrap a single very long line (e.g. CJK pages without
                // line breaks) into maxLen windows so no chunk is oversized.
                var idx = line.startIndex
                while idx < line.endIndex {
                    let end = line.index(idx, offsetBy: maxLen, limitedBy: line.endIndex) ?? line.endIndex
                    appendPiece(String(line[idx..<end]))
                    flush()
                    idx = end
                }
            }
        }
        flush()
        return out
    }

    // MARK: - Visual (image / formula) region index

    /// Detect the on-page regions of embedded image XObjects (photos, scanned
    /// figures and many rasterized formulas) by walking the PDF content stream.
    /// Only the normalized rectangles are stored — never the pixels — so the
    /// book index stays tiny; GPT Vision re-renders a region on demand.
    public func imageRegions(for page: PDFPage) -> [ChunkRegion] {
        guard let cgPage = page.pageRef,
              let pageDict = cgPage.dictionary else { return [] }

        var resources: CGPDFDictionaryRef? = nil
        _ = CGPDFDictionaryGetDictionary(pageDict, "Resources", &resources)
        var xobjects: CGPDFDictionaryRef? = nil
        if let resources { _ = CGPDFDictionaryGetDictionary(resources, "XObject", &xobjects) }

        let contentStream = CGPDFContentStreamCreateWithPage(cgPage)
        defer { CGPDFContentStreamRelease(contentStream) }

        let state = ImageScanState()
        state.xobjects = xobjects
        state.pageBox = page.bounds(for: .mediaBox)
        let info = Unmanaged.passRetained(state).toOpaque()
        defer { Unmanaged<ImageScanState>.fromOpaque(info).release() }

        let table = CGPDFOperatorTableCreate()
        guard let table else { return [] }
        defer { CGPDFOperatorTableRelease(table) }

        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            guard let info else { return }
            let s = Unmanaged<ImageScanState>.fromOpaque(info).takeUnretainedValue()
            s.stack.append(s.ctm)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            guard let info else { return }
            let s = Unmanaged<ImageScanState>.fromOpaque(info).takeUnretainedValue()
            s.ctm = s.stack.popLast() ?? .identity
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            guard let info else { return }
            let s = Unmanaged<ImageScanState>.fromOpaque(info).takeUnretainedValue()
            // Pop order is f,e,d,c,b,a (top→bottom); build (a,b,c,d,e,f).
            var nums: [CGFloat] = []
            var n: CGFloat = 0
            for _ in 0..<6 {
                guard CGPDFScannerPopNumber(scanner, &n) else { break }
                nums.append(n)
            }
            guard nums.count == 6 else { return }
            let t = CGAffineTransform(a: nums[5], b: nums[4], c: nums[3],
                                      d: nums[2], tx: nums[1], ty: nums[0])
            s.ctm = s.ctm.concatenating(t)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            guard let info else { return }
            let s = Unmanaged<ImageScanState>.fromOpaque(info).takeUnretainedValue()
            var namePtr: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &namePtr), let n2 = namePtr else { return }
            let name = String(cString: n2)
            guard s.isImageXObject(name) else { return }
            // The image occupies the unit square in image space, mapped by CTM.
            let unit = CGRect(x: 0, y: 0, width: 1, height: 1).applying(s.ctm)
            if let region = s.normalizedRegion(for: unit) { s.regions.append(region) }
        }

        let scanner = CGPDFScannerCreate(contentStream, table, info)
        defer { CGPDFScannerRelease(scanner) }
        _ = CGPDFScannerScan(scanner)
        return state.regions
            .filter { ChunkRegion(x: $0.x, y: $0.y, width: $0.width, height: $0.height).isUsable }
    }

    /// Render a normalized region of a page for GPT Vision (on demand only).
    public func renderRegionImage(pageNumber: Int, region: ChunkRegion,
                                  maxWidth: CGFloat = 1400) -> PlatformImage? {
        guard let doc = document, let page = doc.page(at: pageNumber - 1) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0 else { return nil }

        let fullW: CGFloat = maxWidth
        let fullH = fullW * bounds.height / bounds.width
        let thumb = page.thumbnail(of: CGSize(width: fullW, height: fullH), for: .mediaBox)

        #if canImport(AppKit)
        var proposed = NSRect(origin: .zero, size: thumb.size)
        guard let cg = thumb.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return nil }
        #elseif canImport(UIKit)
        guard let cg = thumb.cgImage else { return nil }
        #endif

        let r = region.clamped
        let rect = CGRect(x: CGFloat(r.x) * CGFloat(cg.width),
                          y: CGFloat(r.y) * CGFloat(cg.height),
                          width: CGFloat(r.width) * CGFloat(cg.width),
                          height: CGFloat(r.height) * CGFloat(cg.height)).integral
        guard rect.width >= 8, rect.height >= 8, let cropped = cg.cropping(to: rect) else { return nil }
        #if canImport(AppKit)
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
        #elseif canImport(UIKit)
        return UIImage(cgImage: cropped)
        #endif
    }

    /// 区域 JPEG 缓存：同一页同一区域反复提问时不重复「整页渲染 + 裁剪 + 编码」。
    /// 整页 1400px 渲染一次约 20ms、JPEG 编码几毫秒，问答里连点几次就能省下不少。
    private static let regionJPEGCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.countLimit = 96
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    /// Render a normalized region of a page and encode it as JPEG for GPT
    /// Vision (on demand only). Returns nil when the region is too small.
    public func regionImageJPEG(pageNumber: Int, region: ChunkRegion,
                                maxWidth: CGFloat = 1400) -> Data? {
        let cacheKey = "\(pageNumber)|\(region.x),\(region.y),\(region.width),\(region.height)|\(Int(maxWidth))"
        if let hit = Self.regionJPEGCache.object(forKey: cacheKey as NSString) {
            return hit as Data
        }
        guard let doc = document, let page = doc.page(at: pageNumber - 1) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0 else { return nil }
        let fullW: CGFloat = maxWidth
        let fullH = fullW * bounds.height / bounds.width
        let thumb = page.thumbnail(of: CGSize(width: fullW, height: fullH), for: .mediaBox)
        #if canImport(AppKit)
        var proposed = NSRect(origin: .zero, size: thumb.size)
        guard let cg = thumb.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return nil }
        #elseif canImport(UIKit)
        guard let cg = thumb.cgImage else { return nil }
        #endif
        let r = region.clamped
        let rect = CGRect(x: CGFloat(r.x) * CGFloat(cg.width),
                          y: CGFloat(r.y) * CGFloat(cg.height),
                          width: CGFloat(r.width) * CGFloat(cg.width),
                          height: CGFloat(r.height) * CGFloat(cg.height)).integral
        guard rect.width >= 8, rect.height >= 8, let cropped = cg.cropping(to: rect) else { return nil }
        #if canImport(AppKit)
        let rep = NSBitmapImageRep(cgImage: cropped)
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
        else { return nil }
        #elseif canImport(UIKit)
        guard let jpeg = UIImage(cgImage: cropped).jpegData(compressionQuality: 0.85)
        else { return nil }
        #endif
        Self.regionJPEGCache.setObject(jpeg as NSData, forKey: cacheKey as NSString,
                                       cost: jpeg.count)
        return jpeg
    }

    private static func cgColor(hex: String) -> CGColor {
        var s = hex.trimmingCharacters(in: .whitespaces).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r = CGFloat((v >> 16) & 0xFF) / 255
        let g = CGFloat((v >> 8) & 0xFF) / 255
        let b = CGFloat(v & 0xFF) / 255
        return CGColor(red: r, green: g, blue: b, alpha: 1)
    }

    /// OCR the region under an ink annotation. Used for scanned pages (no text
    /// layer) so the quoted context is never just a label — the model receives
    /// the actual printed text / formula beneath the strokes.
    public func ocrTextUnder(_ annotation: Annotation) -> String? {
        guard let img = annotationCropImage(annotation, maxWidth: 1400) else { return nil }
        #if canImport(AppKit)
        var rect = NSRect(origin: .zero, size: img.size)
        guard let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        #elseif canImport(UIKit)
        guard let cg = img.cgImage else { return nil }
        #endif
        let text = OCRTextService.recognizeText(cg).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: Search

    public func search(query: String, scope: SearchScope, currentPage: Int) -> [SearchResult] {
        guard !query.isEmpty, let doc = document else { return [] }
        let allowed: ClosedRange<Int> = (scope == .currentPage)
            ? currentPage...currentPage : 1...max(1, doc.pageCount)

        let selections = doc.findString(query, withOptions: [.caseInsensitive])
        var firstByPage: [Int: PDFSelection] = [:]
        for sel in selections {
            for page in sel.pages {
                let idx = doc.index(for: page) + 1
                guard idx > 0, allowed.contains(idx) else { continue }
                if firstByPage[idx] == nil { firstByPage[idx] = sel }
            }
        }
        return firstByPage.keys.sorted().map { pageNum in
            let snippet = (firstByPage[pageNum]?.string ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let clean = snippet.isEmpty ? "第 \(pageNum) 页匹配到“\(query)”" : snippet
            return SearchResult(pageNumber: pageNum, snippet: clean)
        }
    }
}

/// State carried through a `CGPDFScanner` content-stream walk to locate
/// embedded image XObjects and convert them to normalized page rectangles.
private final class ImageScanState {
    var ctm: CGAffineTransform = .identity
    var stack: [CGAffineTransform] = []
    var regions: [ChunkRegion] = []
    var xobjects: CGPDFDictionaryRef?
    var pageBox: CGRect = .zero

    func isImageXObject(_ name: String) -> Bool {
        guard let xobjects else { return false }
        var dict: CGPDFDictionaryRef? = nil
        guard CGPDFDictionaryGetDictionary(xobjects, name, &dict), let dict else { return false }
        var subtype: UnsafePointer<Int8>? = nil
        guard CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype else { return false }
        return String(cString: subtype) == "Image"
    }

    /// Convert a PDF-space rect (bottom-left origin) to a top-left normalized
    /// region, clipped to the page media box.
    func normalizedRegion(for userRect: CGRect) -> ChunkRegion? {
        let box = pageBox
        guard box.width > 0, box.height > 0 else { return nil }
        let clipped = userRect.intersection(box)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
        let x = (clipped.minX - box.minX) / box.width
        let w = clipped.width / box.width
        let topY = 1 - (clipped.maxY - box.minY) / box.height
        let h = clipped.height / box.height
        return ChunkRegion(x: Double(x), y: Double(topY),
                           width: Double(w), height: Double(h)).clamped
    }
}
