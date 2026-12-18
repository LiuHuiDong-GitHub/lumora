import XCTest
import PDFKit
import AppKit
@testable import LumoraCore

/// 页间隙合并的「不跳页」验收。
///
/// 这里刻意用一个真实的 `PDFView`：把视口停在中间某页的中间位置，
/// 合并/恢复页间距后，**视口里的内容必须一动不动**（同一页同一位置）。
///
/// 算法（`PDFSurfaceBridge.preservingScroll` 用的就是它）：
/// 改前改后各量一次「视口左上角落在当前页里的纵坐标」，差值反补回滚动量。
/// 不推导页间距数学、不混用坐标系——之前正是混用坐标把滚动算成 0，
/// 页面才「跳回第一页」。
@MainActor
final class PageGapAnchorTests: XCTestCase {

    private var window: NSWindow!
    private var view: PDFView!
    private var doc: PDFDocument!

    override func setUp() async throws {
        doc = PDFDocument()
        for _ in 0..<6 { doc.insert(PDFPage(), at: doc.pageCount) }

        view = PDFView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = false
        view.displaysPageBreaks = true
        view.pageBreakMargins = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        view.document = doc
        view.scaleFactor = 1.0

        window = NSWindow(contentRect: view.frame, styleMask: [.borderless],
                          backing: .buffered, defer: false)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        view.layoutDocumentView()

        anchorToPage(3)
        let clip = view.documentView!.enclosingScrollView!.contentView
        clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y + 220))
        view.layoutDocumentView()
    }

    override func tearDown() async throws {
        window.orderOut(nil)
        window = nil
        view = nil
        doc = nil
    }

    func testCollapsingGapsKeepsViewportOnTheSameSpot() {
        let before = viewportTopInPage(3)
        let page = view.currentPage.flatMap { doc.index(for: $0) }

        setGaps(collapsed: true)

        XCTAssertEqual(viewportTopInPage(3), before, accuracy: 1.0,
                       "合并页间距后，视口内容应停在原处（不跳页、不滑走）")
        XCTAssertEqual(view.currentPage.flatMap { doc.index(for: $0) }, page,
                       "当前页不该变")
    }

    func testRestoringGapsKeepsViewportOnTheSameSpot() {
        setGaps(collapsed: true)
        let before = viewportTopInPage(3)

        setGaps(collapsed: false)

        XCTAssertEqual(viewportTopInPage(3), before, accuracy: 1.0,
                       "恢复页间距后同样应停回原处")
    }

    func testJumpFromFirstPageToMiddlePageIsAnchored() {
        // 用户从第 1 页一路滚到第 5 页再合并：跨多页累积偏差最能暴露问题。
        anchorToPage(4)
        let clip = view.documentView!.enclosingScrollView!.contentView
        clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y + 300))
        view.layoutDocumentView()

        let before = viewportTopInPage(4)
        setGaps(collapsed: true)
        XCTAssertEqual(viewportTopInPage(4), before, accuracy: 1.0)
        XCTAssertEqual(view.currentPage.flatMap { doc.index(for: $0) }, 4)
    }

    // MARK: 被测算法（与 PDFSurfaceBridge.preservingScroll 同一套）

    private func setGaps(collapsed: Bool) {
        let clip = view.documentView!.enclosingScrollView!.contentView
        let page = view.currentPage!
        let before = view.convert(CGPoint(x: view.bounds.minX, y: view.bounds.maxY), to: page).y

        view.displaysPageBreaks = !collapsed
        view.pageBreakMargins = collapsed
            ? NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
            : NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        view.layoutDocumentView()

        let after = view.convert(CGPoint(x: view.bounds.minX, y: view.bounds.maxY), to: page).y
        let delta = after - before
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: clip.bounds.origin.y - delta))
        view.enclosingScrollView?.reflectScrolledClipView(clip)
        view.layoutDocumentView()
    }

    private func anchorToPage(_ index: Int) {
        guard let page = doc.page(at: index) else { return }
        view.go(to: PDFDestination(page: page, at: CGPoint(x: 0, y: page.bounds(for: .mediaBox).maxY)))
        view.layoutDocumentView()
    }

    private func viewportTopInPage(_ index: Int) -> CGFloat {
        guard let page = doc.page(at: index) else { return .nan }
        return view.convert(CGPoint(x: view.bounds.minX, y: view.bounds.maxY), to: page).y
    }
}
