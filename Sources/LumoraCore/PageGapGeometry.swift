import CoreGraphics

/// Pure geometry for the "double-click a page gap" gesture: where the invisible
/// hit strips sit, and how much room a gap takes. Kept free of PDFKit/SwiftUI so
/// it can be unit-tested without a window.
public enum PageGapGeometry {
    /// Height (points) of the visible gap between two pages, i.e. PDFKit's
    /// 8pt page-break margin above + below.
    public static let visibleGap: CGFloat = 16

    /// Vertical room the double-click strip occupies.
    public static let hitHeight: CGFloat = 18

    /// Boundaries between consecutive page rects, in overlay coordinates
    /// (top-left origin), clipped to what is on screen.
    ///
    /// - Parameter pageRects: every laid-out page rect, in reading order.
    /// - Parameter visible: the visible overlay rect (used to skip off-screen seams).
    public static func boundaryStrips(pageRects: [CGRect],
                                      visible: CGRect,
                                      hitHeight: CGFloat = PageGapGeometry.hitHeight) -> [CGRect] {
        guard pageRects.count > 1 else { return [] }
        var strips: [CGRect] = []
        for i in 1..<pageRects.count {
            let upper = pageRects[i - 1]
            let lower = pageRects[i]
            // Pages laid out side by side have no horizontal seam.
            guard lower.minY >= upper.midY else { continue }
            let seam = (upper.maxY + lower.minY) / 2
            let strip = CGRect(x: min(upper.minX, lower.minX),
                               y: seam - hitHeight / 2,
                               width: max(upper.width, lower.width),
                               height: hitHeight)
            guard strip.intersects(visible) else { continue }
            strips.append(strip)
        }
        return strips
    }

    /// Gap between the pages as it actually appears on screen.
    public static func gapHeight(pageRects: [CGRect], at index: Int) -> CGFloat {
        guard index > 0, index < pageRects.count else { return visibleGap }
        return max(0, pageRects[index].minY - pageRects[index - 1].maxY)
    }
}
