import XCTest
@testable import LumoraCore

/// 选中文字后的快捷动作：Ask GPT 引用真实文本、write notes 生成浅色透明涂鸦。
@MainActor
final class SelectionQuickActionsTests: XCTestCase {

    private let state = ReaderState.shared

    override func setUp() async throws {
        state.loadSample()
        state.annotations = []
        state.quotedInks = []
        state.textSelection = nil
        state.closeNotePanel()
        state.aiPanelMode = .collapsed
        state.isDirty = false
    }

    override func tearDown() async throws {
        state.annotations = []
        state.quotedInks = []
        state.textSelection = nil
        state.closeNotePanel()
        state.aiPanelMode = .collapsed
        state.isDirty = false
    }

    private func selection(_ text: String = "代表 AI 口语陪练。",
                           page: Int = 2) -> TextSelection {
        TextSelection(page: page, text: text,
                      anchor: CGRect(x: 100, y: 200, width: 160, height: 18),
                      normalizedRects: [NormalizedRect(x: 0.2, y: 0.3, width: 0.5, height: 0.03),
                                        NormalizedRect(x: 0.2, y: 0.34, width: 0.3, height: 0.03)])
    }

    // MARK: 选中态

    func testEmptySelectionIsIgnored() {
        state.setTextSelection(selection("   \n "))
        XCTAssertNil(state.textSelection, "空白选区不应弹出快捷条")
        state.setTextSelection(selection("真实文字"))
        XCTAssertEqual(state.textSelection?.text, "真实文字")
        state.clearTextSelection()
        XCTAssertNil(state.textSelection)
    }

    // MARK: Ask GPT

    func testQuoteSelectionFeedsRawTextIntoTheComposer() {
        state.setTextSelection(selection("代表 AI 口语陪练。"))
        state.quoteTextSelection(page: 2, text: "代表 AI 口语陪练。")

        XCTAssertEqual(state.aiPanelMode, .input, "应直接进入 AI 输入框")
        XCTAssertEqual(state.quotedInks.count, 1)
        let quote = try? XCTUnwrap(state.quotedInks.first)
        XCTAssertEqual(quote?.text, "代表 AI 口语陪练。", "引用的必须是文本本身，不是截图")
        XCTAssertEqual(quote?.pageNumber, 2)
        XCTAssertNil(quote?.image, "文本引用不需要截图")
        XCTAssertNil(state.textSelection, "点击后收起快捷条")
    }

    // MARK: write notes

    func testWriteNotesCreatesATranslucentHighlightAndOpensThePanel() {
        state.setTextSelection(selection())
        let id = state.highlightTextSelection(page: 2, text: "代表 AI 口语陪练。",
                                              rects: selection().normalizedRects)

        guard let ann = state.annotations.first(where: { $0.id == id }) else {
            return XCTFail("应新增一个高亮涂鸦标注")
        }
        XCTAssertEqual(ann.kind, .highlight)
        XCTAssertEqual(ann.pageNumber, 2)
        XCTAssertEqual(ann.highlightRects?.count, 2, "每一行选区各一块涂鸦")
        XCTAssertEqual(ann.highlightRects?.first?.x ?? -1, 0.2, accuracy: 0.001)
        XCTAssertTrue(ann.strokes.isEmpty, "高亮不是手写笔迹")
        XCTAssertTrue(state.isDirty, "需要写回 .lumora")

        // 面板直接锚在这一段文字上，方便补笔记。
        XCTAssertEqual(state.notePanel?.annotationID, id)
        XCTAssertEqual(state.notePanelPhase, .open)
        XCTAssertNil(state.textSelection)
    }

    func testHighlightAndItsNoteSurviveTheLumoraRoundTrip() throws {
        let id = state.highlightTextSelection(page: 3, text: "被引用的原文",
                                              rects: [NormalizedRect(x: 0.1, y: 0.2,
                                                                     width: 0.4, height: 0.04)])
        state.upsertNotePanel(target: NotePanelTarget(annotationID: id, pageNumber: 3),
                              content: "这段的笔记", source: .keyboard,
                              imageBase64s: [], strokes: [])

        let payload = state.makeNotesFile()
        let data = try JSONEncoder().encode(payload)
        let decoded = try JSONDecoder().decode(LumoraNotesFile.self, from: data)

        let ann = try XCTUnwrap(decoded.annotations.first { $0.id == id })
        XCTAssertEqual(ann.kind, .highlight)
        XCTAssertEqual(ann.highlightRects?.first?.width ?? 0, 0.4, accuracy: 0.001)
        XCTAssertEqual(decoded.notes.first { $0.annotationId == id }?.content, "这段的笔记")
    }

    /// 旧的 `.lumora`（没有 highlightRects 字段）必须照旧解码。
    func testOldAnnotationPayloadStillDecodes() throws {
        let json = """
        {"id":"old-1","pageNumber":1,"kind":"ink","strokes":[],"anchor":{"x":0.5,"y":0.5},
         "createdAt":"2026-01-01T00:00:00Z"}
        """.data(using: .utf8)!
        let ann = try JSONDecoder().decode(Annotation.self, from: json)
        XCTAssertEqual(ann.kind, .ink)
        XCTAssertNil(ann.highlightRects)
    }
}
