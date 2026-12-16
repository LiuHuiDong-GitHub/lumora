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
