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

    /// Overlay (SwiftUI) rect for a rect expressed in the given page's own space.
    func overlayRect(_ pageSpaceRect: CGRect, on page: PDFPage) -> CGRect? {
        guard let pdfView else { return nil }
        let nsRect = pdfView.convert(pageSpaceRect, from: page)
        return toOverlay(nsRect, in: pdfView)
    }

    /// Normalized line rects for a PDF selection (page space → 0…1).
    func normalizedLineRects(of selection: PDFSelection, on page: PDFPage) -> [NormalizedRect] {
        let b = page.bounds(for: .mediaBox)
        let lines = selection.selectionsByLine()
        let rects = lines.map { $0.bounds(for: page) }.filter { !$0.isEmpty }
        let all = rects.isEmpty ? [selection.bounds(for: page)] : rects
        return all.filter { !$0.isEmpty }.map { r in
            NormalizedRect(x: Double((r.minX - b.minX) / max(b.width, 1)),
                           y: Double((r.minY - b.minY) / max(b.height, 1)),
                           width: Double(r.width / max(b.width, 1)),
                           height: Double(r.height / max(b.height, 1)))
        }
    }

    /// Drop the PDFView's own selection highlight (after a quick action fires).
    func clearVisualSelection() {
        pdfView?.clearSelection()
    }

    /// 当前已经生效的页间隙状态（由 `PDFKitSurface` 读取，避免重复套用）。
    private(set) var appliedGapCollapsed: Bool?
    /// 正在为「改布局后归位」而调整滚动：这期间 PDFView 发的翻页通知不算用户翻页。
    private(set) var isAdjustingScroll = false

    /// 合并 / 恢复页间隙。
    ///
    /// 关键是**锚定当前阅读位置**：先记下「当前页顶 + 页内偏移」，改完页面
    /// 布局后把这个相对位置摆回去，所以页面不会跳到别的页；`animated` 为真时
    /// 用 0.18s 的滑行把视图送回锚点，视觉上就是页面「滑拢」而不是硬切。
    func setPageGaps(collapsed: Bool, animated: Bool) {
        guard let pdfView else { return }
        guard appliedGapCollapsed != collapsed else { return }
        appliedGapCollapsed = collapsed
        preservingScroll(animated: animated) {
            pdfView.displaysPageBreaks = !collapsed
            pdfView.pageBreakMargins = collapsed
                ? NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
                : NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        }
    }

    /// Runs `changes` (e.g. a display-document rebuild) while keeping the user's
    /// scroll position: the offset relative to the current page's top is
    /// restored afterwards, so trimming the virtual page doesn't jump the view.
    func preservingScroll(animated: Bool = false, _ changes: () -> Void) {
        guard let pdfView, let doc = pdfView.document,
              let page = pdfView.currentPage,
              let clip = pdfView.documentView?.enclosingScrollView?.contentView else {
            changes()
            return
        }
        let displayIndex = doc.index(for: page)
        let pageTopBefore = pdfView.convert(cgPointOnPageTop(page), from: page).y
        let relativeY = clip.bounds.origin.y - pageTopBefore
        let originX = clip.bounds.origin.x

        isAdjustingScroll = true
        defer { isAdjustingScroll = false }
        changes()
        pdfView.layoutDocumentView()

        guard let newDoc = pdfView.document,
              displayIndex < newDoc.pageCount,
              let newPage = newDoc.page(at: displayIndex) else { return }
        let pageTopAfter = pdfView.convert(cgPointOnPageTop(newPage), from: newPage).y
        let target = NSPoint(x: originX, y: pageTopAfter + relativeY)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                clip.animator().setBoundsOrigin(target)
            } completionHandler: {
                pdfView.enclosingScrollView?.reflectScrolledClipView(clip)
            }
        } else {
            clip.scroll(to: target)
            pdfView.enclosingScrollView?.reflectScrolledClipView(clip)
        }
        pdfView.layoutDocumentView()
    }

    private func cgPointOnPageTop(_ page: PDFPage) -> CGPoint {
        let b = page.bounds(for: .mediaBox)
        return CGPoint(x: b.minX, y: b.maxY)
    }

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
