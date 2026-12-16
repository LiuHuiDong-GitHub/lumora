import SwiftUI
import PDFKit
import LumoraCore

/// Translates between the PDFView (page coordinates, bottom-left origin) and
/// the SwiftUI drawing overlay (top-left origin). This is what makes ink and
/// callout bubbles stay glued to a page while scrolling and zooming.
@MainActor
final class PDFSurfaceBridge {
    weak var pdfView: PDFView?

    /// Full overlay rect for a page (SwiftUI top-left coordinates), or nil if
    /// the page isn't laid out / visible.
    func pageRect(_ pageNumber: Int) -> CGRect? {
        guard let pdfView, let doc = pdfView.document else { return nil }
        let display = ReaderState.shared.displayIndex(forPDFPage: pageNumber)
        guard display >= 0, display < doc.pageCount,
              let page = doc.page(at: display) else { return nil }
        let nsRect = pdfView.convert(page.bounds(for: .mediaBox), from: page)
        return toOverlay(nsRect, in: pdfView)
    }

    /// Overlay rect for a 0-based display index (used to place virtual pages).
    func rect(forDisplayIndex d: Int) -> CGRect? {
        guard let pdfView, let doc = pdfView.document,
              d >= 0, d < doc.pageCount, let page = doc.page(at: d) else { return nil }
        let nsRect = pdfView.convert(page.bounds(for: .mediaBox), from: page)
        return toOverlay(nsRect, in: pdfView)
    }

    func overlaySize() -> CGSize { pdfView?.bounds.size ?? .zero }

    /// Hit-test a point in overlay coordinates → page + normalized point.
    func pageHit(at point: CGPoint) -> (page: Int, normalized: Point)? {
        guard let pdfView, let doc = pdfView.document else { return nil }
        let nsPoint = toNS(point, in: pdfView)
        guard let page = pdfView.page(for: nsPoint, nearest: true) else { return nil }
        let display = doc.index(for: page)
        // Virtual pages carry no ink/annotations, so ignore hits on them.
        guard let pageIdx = ReaderState.shared.pdfPage(forDisplayIndex: display) else { return nil }
        let b = page.bounds(for: .mediaBox)
        let p = pdfView.convert(nsPoint, to: page)
        let nx = (p.x - b.minX) / max(b.width, 1)
        let ny = 1 - (p.y - b.minY) / max(b.height, 1)
        return (pageIdx, Point(x: Double(nx), y: Double(ny)).clamped())
    }

    /// Overlay point for a normalized page point.
    public func screenPoint(page: Int, normalized: Point) -> CGPoint? {
        guard let rect = pageRect(page) else { return nil }
        return CGPoint(x: rect.minX + CGFloat(normalized.x) * rect.width,
                       y: rect.minY + CGFloat(normalized.y) * rect.height)
    }

    /// Page numbers (real PDF pages) that currently have on-screen rects.
    func visiblePages() -> [Int] {
        guard let pdfView, let doc = pdfView.document else { return [] }
        var result: [Int] = []
        let visible = pdfView.bounds
        for i in 0..<doc.pageCount {
            guard let original = ReaderState.shared.pdfPage(forDisplayIndex: i),
                  let page = doc.page(at: i) else { continue }
            let nsRect = pdfView.convert(page.bounds(for: .mediaBox), from: page)
            if nsRect.intersects(visible) { result.append(original) }
        }
        return result
    }

    // MARK: Conversions

    private func toOverlay(_ nsRect: CGRect, in view: NSView) -> CGRect {
        let h = view.bounds.height
        return CGRect(x: nsRect.minX, y: h - nsRect.maxY,
                      width: nsRect.width, height: nsRect.height)
    }

    private func toNS(_ p: CGPoint, in view: NSView) -> CGPoint {
        CGPoint(x: p.x, y: view.bounds.height - p.y)
    }
}
