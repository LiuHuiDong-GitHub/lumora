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

    /// 执行 `changes` 后把**视口里的内容**锁回原位。
    ///
    /// 做法是「改前改后各量一次」：记下视口左上角落在当前页里的纵坐标，
    /// 布局变完再量一次，两者差值就是要补的滚动量。
    /// 这样不依赖任何坐标系假设（PDFView 的视图坐标上下翻转、文档视图又是
    /// 另一套），也不需要推导页间距的数学——缩放、页高变化都自动成立。
    ///
    /// 曾经这里混用两套坐标算目标值，结果滚动被算成 0/负数，
    /// 页面就「跳回第一页」。
    func preservingScroll(animated: Bool = false, _ changes: () -> Void) {
        guard let pdfView,
              let page = pdfView.currentPage,
              let clip = pdfView.documentView?.enclosingScrollView?.contentView else {
            changes()
            pdfView?.layoutDocumentView()
            return
        }

        func viewportTopInPage() -> CGFloat {
            let top = CGPoint(x: pdfView.bounds.minX, y: pdfView.bounds.maxY)
            return pdfView.convert(top, to: page).y
        }

        let before = viewportTopInPage()

        isAdjustingScroll = true
        defer { isAdjustingScroll = false }
        changes()
        pdfView.layoutDocumentView()

        let delta = viewportTopInPage() - before
        guard abs(delta) > 0.01 else { return }
        let target = NSPoint(x: clip.bounds.origin.x, y: clip.bounds.origin.y - delta)

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                clip.animator().setBoundsOrigin(target)
            } completionHandler: {
                pdfView.enclosingScrollView?.reflectScrolledClipView(clip)
                pdfView.layoutDocumentView()
            }
        } else {
            clip.scroll(to: target)
            pdfView.enclosingScrollView?.reflectScrolledClipView(clip)
            pdfView.layoutDocumentView()
        }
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
