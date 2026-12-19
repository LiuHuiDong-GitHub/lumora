import XCTest
@testable import LumoraCore

/// 本轮交互改造的回归测试：
/// · Esc 清空草稿 / 点面板外只收缩（内容保留）
/// · 面板「上次收缩位置」记忆
/// · 书签位置 + 前五字标题
/// · 当前页文本的 OCR 回退（扫描版）
@MainActor
final class AiComposerAndBookmarkTests: XCTestCase {

    private let state = ReaderState.shared

    override func setUp() async throws {
        state.loadSample()
        state.aiDraft = ""
        state.quotedInks = []
        state.aiPanelMode = .collapsed
        state.bookmarks = []
    }

    override func tearDown() async throws {
        state.aiDraft = ""
        state.quotedInks = []
        state.aiPanelMode = .collapsed
        state.bookmarks = []
        state.closeDocument()
    }

    // MARK: Esc vs 点击外部

    func testEscClearsDraftAndQuotes() {
        state.aiDraft = "临时的提问"
        state.quotedInks = [QuotedInk(label: "引用", text: "内容", pageNumber: 1)]
        state.aiPanelMode = .input

        state.dismissAiComposerClearingDraft()

        XCTAssertEqual(state.aiPanelMode, .collapsed)
        XCTAssertEqual(state.aiDraft, "", "Esc 必须清空输入内容")
        XCTAssertTrue(state.quotedInks.isEmpty, "Esc 必须清空引用")
    }

    func testClickingOutsideKeepsDraft() {
        state.aiDraft = "还没发的问题"
        state.quotedInks = [QuotedInk(label: "引用", text: "内容", pageNumber: 1)]
        state.aiPanelMode = .bottom

        state.collapseAiPanelKeepingDraft()

        XCTAssertEqual(state.aiPanelMode, .collapsed)
        XCTAssertEqual(state.aiDraft, "还没发的问题", "点空白只收缩，内容要留着")
        XCTAssertEqual(state.quotedInks.count, 1)
    }

    // MARK: 面板位置记忆

    func testPanelPreferredPlaceIsRemembered() {
        state.aiPanelMode = .side
        XCTAssertEqual(state.aiPanelPreferredMode, .side, "右侧展开后要记住右侧")

        state.aiPanelMode = .collapsed
        state.reopenAiPanelAtPreferredPlace()
        XCTAssertEqual(state.aiPanelMode, .side, "下次点搜索框应从上次的位置展开")

        state.aiPanelMode = .bottom
        XCTAssertEqual(state.aiPanelPreferredMode, .bottom)
        state.aiPanelMode = .collapsed
        state.reopenAiPanelAtPreferredPlace()
        XCTAssertEqual(state.aiPanelMode, .bottom)
    }

    // MARK: 书签

    func testBookmarkKeepsAnchorAndShortTitle() {
        let bm = state.addBookmark(page: 3, anchorY: 0.42, title: "控制论的基本思想")
        XCTAssertEqual(bm.pageNumber, 3)
        XCTAssertEqual(bm.anchorY ?? -1, 0.42, accuracy: 0.001)
        XCTAssertEqual(bm.shortTitle, "控制论的基", "目录里只显示前五个字")
        XCTAssertFalse(state.bookmarkPlacementMode, "放置完自动退出书签光标")
        XCTAssertEqual(state.bookmarks(onPage: 3).count, 1)
    }

    func testBookmarkRenameFallsBackToPageTitle() {
        let bm = state.addBookmark(page: 5, anchorY: 0.1, title: "初始")
        state.renameBookmark(id: bm.id, title: "   ")
        XCTAssertEqual(state.bookmarks.first?.title, "第 5 页", "空标题回退成页码")
        state.renameBookmark(id: bm.id, title: "反馈回路")
        XCTAssertEqual(state.bookmarks.first?.shortTitle, "反馈回路")
    }

    // MARK: 当前页文本（扫描版回退 OCR）

    func testCurrentPageTextPrefersTextLayer() {
        let text = state.currentPageText()
        XCTAssertNotNil(text, "示例文档有文本层，应直接取到正文")
        XCTAssertFalse(text?.isEmpty ?? true)
    }

    func testOutOfRangePageHasNoText() {
        // 越界页不返回任何正文（也绝不回退到别的页/别的书的内容）。
        XCTAssertNil(state.currentPageTextForTesting(page: 99_999))
        XCTAssertNil(state.currentPageTextForTesting(page: 0))
    }

    // MARK: 引用附件

    func testAttachFilePullsReadableText() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("attach-\(UUID().uuidString).txt")
        try "这是一份可读附件的内容。".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        state.attachFile(url)

        XCTAssertEqual(state.quotedInks.count, 1)
        XCTAssertEqual(state.quotedInks.first?.kind, .file)
        XCTAssertTrue(state.quotedInks.first?.text?.contains("可读附件") ?? false,
                      "文本附件应带出正文，模型才能回答问题")
    }
}
