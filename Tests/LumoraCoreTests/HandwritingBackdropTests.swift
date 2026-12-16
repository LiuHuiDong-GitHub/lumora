import XCTest
@testable import LumoraCore

/// 手稿底图（iPad / iPhone 连续互通速绘）与面板页签记忆的回归测试。
@MainActor
final class HandwritingBackdropTests: XCTestCase {

    private let state = ReaderState.shared

    override func setUp() async throws {
        state.loadSample()
        state.notes = []
        state.closeNotePanel()
        state.notePanelMode = .text
        state.isDirty = false
    }

    override func tearDown() async throws {
        state.notes = []
        state.closeNotePanel()
        state.notePanelMode = .text
        state.isDirty = false
    }

    private let target = NotePanelTarget(annotationID: "hand-1", pageNumber: 2)
    /// 1×1 PNG — 只要能当速绘图像存下来即可。
    private let sketchBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

    func testSketchBackdropAloneCreatesANote() {
        state.openNotePanel(annotationID: target.annotationID, page: 2)
        let note = state.upsertNotePanel(target: target, content: nil, source: .applePencil,
                                         imageBase64s: [], strokes: [],
                                         backdropBase64: sketchBase64)

        XCTAssertNotNil(note, "只有速绘底图也应该保存（不会被当成空笔记）")
        XCTAssertEqual(note?.handwritingBackdropBase64, sketchBase64)
        XCTAssertEqual(note?.source, .applePencil)
        XCTAssertTrue(state.isDirty)
    }

    func testBackdropSurvivesTheLumoraRoundTrip() throws {
        _ = state.upsertNotePanel(target: target, content: "手写说明", source: .applePencil,
                                  imageBase64s: [], strokes: [],
                                  backdropBase64: sketchBase64)

        let data = try JSONEncoder().encode(state.makeNotesFile())
        let decoded = try JSONDecoder().decode(LumoraNotesFile.self, from: data)
        let note = try XCTUnwrap(decoded.notes.first { $0.annotationId == target.annotationID })
        XCTAssertEqual(note.handwritingBackdropBase64, sketchBase64,
                       "速绘底图必须随 .lumora 一起保存")
        XCTAssertEqual(note.content, "手写说明")
    }

    func testClearingTheBackdropKeepsOtherContent() {
        _ = state.upsertNotePanel(target: target, content: nil, source: .applePencil,
                                  imageBase64s: [], strokes: [], backdropBase64: sketchBase64)
        let stroke = Stroke(points: [Point(x: 0.1, y: 0.1), Point(x: 0.4, y: 0.5)],
                            colorHex: "#202020", lineWidth: 2)
        // 「清空」= 底图与笔迹一起清掉，但文字还在时笔记不能消失。
        let note = state.upsertNotePanel(target: target, content: "仍在", source: .applePencil,
                                         imageBase64s: [], strokes: [stroke],
                                         backdropBase64: "")
        XCTAssertNotNil(note)
        XCTAssertTrue((note?.handwritingBackdropBase64 ?? "").isEmpty, "底图应被清掉")
    }

    func testOldNotePayloadWithoutBackdropStillDecodes() throws {
        let json = """
        {"id":"n1","pageNumber":2,"content":"旧笔记","source":"keyboard","createdAt":"x","updatedAt":"x"}
        """.data(using: .utf8)!
        let note = try JSONDecoder().decode(Note.self, from: json)
        XCTAssertNil(note.handwritingBackdropBase64)
        XCTAssertEqual(note.content, "旧笔记")
    }

    // MARK: 页签记忆

    func testPanelTabIsRememberedAcrossOpenings() {
        XCTAssertEqual(state.notePanelMode, .text)
        state.notePanelMode = .handwriting
        state.openNotePanel(annotationID: "hand-1", page: 2)
        state.closeNotePanel()
        state.openNotePanel(annotationID: "hand-2", page: 3)
        XCTAssertEqual(state.notePanelMode, .handwriting, "关掉再打开还停在手稿页")
    }
}
