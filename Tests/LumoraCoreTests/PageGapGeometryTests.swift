import XCTest
import CoreGraphics
@testable import LumoraCore

/// 页间隙双击热区（PDF 页间距合并手势）的几何测试：
/// 每一对相邻页面之间都要有一条可双击的条带，页间距为 0 时手势仍然可逆。
final class PageGapGeometryTests: XCTestCase {

    private let width: CGFloat = 612
    private let pageHeight: CGFloat = 792
    private let gap = PageGapGeometry.visibleGap

    /// Three stacked pages with the visible 16pt gaps.
    private func stackedPages(gap: CGFloat) -> [CGRect] {
        (0..<3).map { i in
            CGRect(x: 100, y: CGFloat(i) * (pageHeight + gap),
                   width: width, height: pageHeight)
        }
    }

    func testEverySeamGetsOneStrip() {
        let pages = stackedPages(gap: gap)
        let visible = CGRect(x: 0, y: 0, width: 900, height: 100_000)
        let strips = PageGapGeometry.boundaryStrips(pageRects: pages, visible: visible)

        XCTAssertEqual(strips.count, 2, "3 页之间有 2 条间隙热区")
        for (i, strip) in strips.enumerated() {
            let upper = pages[i], lower = pages[i + 1]
            XCTAssertEqual(strip.midY, (upper.maxY + lower.minY) / 2, accuracy: 0.5,
                           "热区落在页间隙正中")
            XCTAssertEqual(strip.height, PageGapGeometry.hitHeight, accuracy: 0.5,
                           "热区高度覆盖整个间隙，方便双击命中")
            XCTAssertEqual(strip.width, width, accuracy: 0.5)
        }
    }

    func testStripsStayReversibleWhenGapsAreZero() {
        let pages = stackedPages(gap: 0)   // 已合并：页与页紧贴
        let visible = CGRect(x: 0, y: 0, width: 900, height: 100_000)
        let strips = PageGapGeometry.boundaryStrips(pageRects: pages, visible: visible)

        XCTAssertEqual(strips.count, 2, "合并后仍保留可双击的接缝，手势可逆")
        XCTAssertEqual(strips[0].midY, pages[0].maxY, accuracy: 0.5)
        XCTAssertEqual(PageGapGeometry.gapHeight(pageRects: pages, at: 1), 0, accuracy: 0.01)
    }

    func testOffscreenSeamsAreSkipped() {
        let pages = stackedPages(gap: gap)
        // Nothing near a seam yet.
        let visible = CGRect(x: 0, y: 0, width: 900, height: pageHeight - 40)
        XCTAssertEqual(PageGapGeometry.boundaryStrips(pageRects: pages, visible: visible).count, 0,
                       "屏幕外的接缝不生成热区")

        // Scrolled onto the second page: only its bottom seam is on screen.
        // (Insets by the strip's 1pt bleed into the page above the seam.)
        let secondPage = CGRect(x: 0, y: pageHeight + gap + 12, width: 900, height: pageHeight + 12)
        let strips = PageGapGeometry.boundaryStrips(pageRects: pages, visible: secondPage)
        XCTAssertEqual(strips.count, 1, "只给当前可见的接缝生成热区")
        XCTAssertEqual(strips[0].midY, (pages[1].maxY + pages[2].minY) / 2, accuracy: 0.5)
    }

    func testSinglePageHasNoSeam() {
        let strips = PageGapGeometry.boundaryStrips(
            pageRects: [CGRect(x: 0, y: 0, width: width, height: pageHeight)],
            visible: CGRect(x: 0, y: 0, width: 900, height: 900))
        XCTAssertTrue(strips.isEmpty)
    }

    func testVisibleGapMatchesPDFKitMargins() {
        XCTAssertEqual(PageGapGeometry.visibleGap, ReaderState.pageGapHeight, accuracy: 0.01,
                       "16pt = PDFKit 上 8pt + 下 8pt 的页间距")
    }
}
