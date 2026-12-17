import XCTest
import SwiftUI
import AppKit
import PDFKit
@testable import LumoraUI
@testable import LumoraCore

/// 这一轮十项改造里「行为型」的验收：引用内容、文档切换、页间隙合并、
/// 文本编辑区滚动条、双按钮共用同一套样式。
@MainActor
final class ReaderNotesUXTests: XCTestCase {

    private let state = ReaderState.shared

    override func setUp() async throws {
        state.closeNotePanel()
        state.notes = []
        state.annotations = []
        state.conversations = []
        state.currentConversationID = nil
        state.quotedInks = []
        state.isDirty = false
    }

    override func tearDown() async throws {
        state.closeNotePanel()
        state.notes = []
        state.conversations = []
        state.currentConversationID = nil
        state.quotedInks = []
        state.isDirty = false
    }

    // MARK: ⑩ 引用的是内容，不是页码

    func testQuoteTextSelectionCarriesTheSelectedText() {
        state.quoteTextSelection(page: 7, text: "  牛顿第二定律 F = ma  ")

        XCTAssertEqual(state.quotedInks.count, 1)
        let quote = state.quotedInks[0]
        XCTAssertEqual(quote.text, "牛顿第二定律 F = ma",
                       "引用里必须带上选中的文字内容")
        XCTAssertEqual(quote.pageNumber, 7)
        XCTAssertTrue(quote.label.contains("选中文本"))
    }

    func testQuoteTextSelectionFallsBackToAScreenshotWhenTextIsUnreadable() {
        let rects = [NormalizedRect(x: 0.1, y: 0.5, width: 0.6, height: 0.1)]
        state.quoteTextSelection(page: 3, text: "   \n  ", rects: rects)

        XCTAssertEqual(state.quotedInks.count, 1, "文字不可识别时也要能引用")
        let quote = state.quotedInks[0]
        XCTAssertTrue(quote.label.contains("截图"), "应退化为「选段截图」引用")
        XCTAssertEqual(quote.pageNumber, 3)
    }

    func testNothingIsQuotedForAnEmptySelectionWithoutRects() {
        state.quoteTextSelection(page: 3, text: "   ")
        XCTAssertTrue(state.quotedInks.isEmpty, "空选区不该产生引用")
    }

    /// 多行选中矩形 → 截图区域：PDF 的 y 从页底算，区域坐标从页顶算，必须翻转。
    func testUnionRegionFlipsPageCoordinates() throws {
        // 页面靠上的一条线（PDF 里 y 大）：0.8…0.9 → 从页顶算应是 0.1…0.2
        let rects = [NormalizedRect(x: 0.2, y: 0.8, width: 0.4, height: 0.1)]
        let region = try XCTUnwrap(ReaderState.unionRegion(of: rects))
        XCTAssertEqual(region.y, 0.09, accuracy: 0.02, "顶部线段的区域应从页顶附近开始")
        XCTAssertEqual(region.height, 0.12, accuracy: 0.03)
        XCTAssertEqual(region.x, 0.19, accuracy: 0.02)
        XCTAssertEqual(region.width, 0.42, accuracy: 0.02)
    }

    func testUnionRegionSpansMultipleLines() throws {
        let rects = [
            NormalizedRect(x: 0.1, y: 0.7, width: 0.5, height: 0.05),
            NormalizedRect(x: 0.1, y: 0.6, width: 0.8, height: 0.05)
        ]
        let region = try XCTUnwrap(ReaderState.unionRegion(of: rects))
        XCTAssertEqual(region.x, 0.09, accuracy: 0.02)
        XCTAssertEqual(region.width, 0.82, accuracy: 0.03, "应覆盖最宽的那一行")
        XCTAssertGreaterThan(region.height, 0.1, "应跨两行")
    }

    // MARK: ⑧ 切换 PDF 后 AI 历史跟着走

    func testOpeningAnotherDocumentClearsPreviousAiThreads() async throws {
        let first = try makePDF(named: "first")
        let second = try makePDF(named: "second")
        defer { try? FileManager.default.removeItem(at: first.deletingLastPathComponent()) }

        state.open(url: first)
        try await waitUntilLoaded()
        state.conversations = [AIConversation(title: "第一个 PDF 的问题",
                                              messages: [], createdAt: "1", updatedAt: "1")]
        state.currentConversationID = state.conversations[0].id
        state.quotedInks = [QuotedInk(label: "选中文本 · 第 1 页", text: "旧引用", pageNumber: 1)]

        state.open(url: second)
        try await waitUntilLoaded()

        XCTAssertTrue(state.conversations.isEmpty,
                      "第二个 PDF 不该顶着第一个 PDF 的问答历史")
        XCTAssertNil(state.currentConversationID)
        XCTAssertTrue(state.quotedInks.isEmpty, "旧引用也必须清掉")
        XCTAssertEqual(state.pdfInfo.fileName, second.lastPathComponent)
    }

    func testLateLoadOfThePreviousDocumentCannotOverwriteTheCurrentOne() async throws {
        let first = try makePDF(named: "first")
        let second = try makePDF(named: "second")
        defer { try? FileManager.default.removeItem(at: first.deletingLastPathComponent()) }

        // 连续打开两个：先发起的加载即使后完成，也不能覆盖当前文档。
        state.open(url: first)
        state.open(url: second)
        try await waitUntilLoaded()
        // 再给「迟到的旧加载」一点时间完成，确认它没有把状态改回去。
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(state.pdfInfo.fileName, second.lastPathComponent,
                       "晚到的旧文档加载不能覆盖当前文档")
    }

    func testRestoringNotesPointsCurrentConversationAtThatDocument() {
        let older = AIConversation(title: "旧会话", messages: [], createdAt: "1", updatedAt: "1")
        let newer = AIConversation(title: "新会话", messages: [], createdAt: "2", updatedAt: "9")
        let file = LumoraNotesFile(pdfFileName: "x.pdf", pdfFilePath: nil, pdfPageCount: 3,
                                   isScanned: false, outline: [], ocrTextByPage: [:],
                                   annotations: [], notes: [], bookmarks: [],
                                   aiConversations: [older, newer],
                                   createdAt: "1", updatedAt: "9")
        state.currentConversationID = "some-other-document-thread"
        state.quotedInks = [QuotedInk(label: "x", text: "y", pageNumber: 1)]

        state.applyNotesFile(file)

        XCTAssertEqual(state.currentConversationID, newer.id,
                       "恢复文档时应指向这份文档里最近的一条会话")
        XCTAssertTrue(state.quotedInks.isEmpty)
    }

    // MARK: ⑨ 页间隙合并

    func testPageGapToggleIsIdempotent() {
        state.setPageGapsCollapsed(false)
        XCTAssertFalse(state.pageGapsCollapsed)
        let tick = state.displayTick
        state.setPageGapsCollapsed(false)
        XCTAssertEqual(state.displayTick, tick, "状态没变就不该触发重绘")

        state.setPageGapsCollapsed(true)
        XCTAssertTrue(state.pageGapsCollapsed)
        XCTAssertNotEqual(state.displayTick, tick)
        state.setPageGapsCollapsed(false)
        XCTAssertFalse(state.pageGapsCollapsed)
    }

    // MARK: ⑥ 文本编辑区滚动条

    func testTextEditorUsesOverlayScrollersThatAutoHide() throws {
        let long = String(repeating: "长文本\n", count: 200)
        let host = NSHostingView(rootView: ScrollableTextEditor(text: .constant(long)))
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        host.layoutSubtreeIfNeeded()

        let scrollView = try XCTUnwrap(host.firstDescendant(of: NSScrollView.self),
                                       "文本编辑区应基于 NSScrollView")
        XCTAssertTrue(scrollView.hasVerticalScroller, "长文本必须有竖向滚动条")
        XCTAssertEqual(scrollView.scrollerStyle, .overlay, "应为浮层滚动条")
        XCTAssertTrue(scrollView.autohidesScrollers, "停下后应自动隐藏")
        XCTAssertNotNil(host.firstDescendant(of: NSTextView.self))
    }

    // MARK: ① 双按钮共用同一套样式

    func testSelectionBarAndInkBarRenderTheSameDualActionBar() throws {
        let selectionBar = SelectionQuickActionsBar(onAskGPT: {}, onWriteNotes: {})
        let inkBar = DualActionBar(leading: .init(title: "Ask GPT") {},
                                   trailing: .init(title: "write notes") {})
        let selectionWidth = try fittingSize(selectionBar)
        let inkWidth = try fittingSize(inkBar)
        XCTAssertEqual(selectionWidth.width, inkWidth.width, accuracy: 0.5,
                       "选中文字的双按钮与笔迹的双按钮必须同宽（同一套内边距）")
        XCTAssertEqual(selectionWidth.height, inkWidth.height, accuracy: 0.5)
    }

    func testDualActionBarIsTighterThanTheOldPadding() throws {
        // 旧版：内层左右 8、上下 3，外层左右 6、上下 5。
        // 新版：内层左右 4、上下 2，外层左右 3、上下 3 —— 整体明显更紧凑。
        let bar = DualActionBar(leading: .init(title: "Ask GPT") {},
                                trailing: .init(title: "write notes") {})
        let size = try fittingSize(bar)
        XCTAssertLessThan(size.height, 26, "高度应比旧版更紧凑（实测 \(size.height)）")
        XCTAssertGreaterThan(size.height, 14)
    }

    // MARK: 工具

    private func fittingSize<V: View>(_ view: V) throws -> CGSize {
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    private func makePDF(named name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LumoraSwitch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(name).pdf")
        let doc = PDFDocument()
        for _ in 0..<3 {
            let page = PDFPage()
            doc.insert(page, at: doc.pageCount)
        }
        XCTAssertTrue(doc.write(to: url))
        return url
    }

    private func waitUntilLoaded(timeout: TimeInterval = 8) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        // 等加载开始再等它结束，避免瞬间断言。
        try await Task.sleep(nanoseconds: 120_000_000)
        while Date() < deadline {
            if !state.isLoadingDocument { return }
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        XCTFail("文档加载超时")
    }
}

/// `NSViewRepresentableContext` 无法直接构造，所以测试里统一从真实视图层级里找控件。
private extension NSView {
    func firstDescendant<T: NSView>(of type: T.Type) -> T? {
        for sub in subviews {
            if let match = sub as? T { return match }
            if let nested = sub.firstDescendant(of: type) { return nested }
        }
        return nil
    }
}
