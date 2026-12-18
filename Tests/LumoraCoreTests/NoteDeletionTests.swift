import XCTest
@testable import LumoraCore

/// 笔记删除（右侧略缩 ✕）与「当天首次提示」的回归测试。
@MainActor
final class NoteDeletionTests: XCTestCase {

    private let state = ReaderState.shared
    private let bounds = CGSize(width: 1000, height: 800)

    override func setUp() async throws {
        state.loadSample()
        state.notes = []
        state.closeNotePanel()
        state.isDirty = false
    }

    override func tearDown() async throws {
        state.notes = []
        state.closeNotePanel()
        state.isDirty = false
    }

    private func makeNote(page: Int, text: String,
                          annotationId: String? = nil) -> Note {
        Note(pageNumber: page, annotationId: annotationId, content: text,
             source: .keyboard, createdAt: "x", updatedAt: "x")
    }

    // MARK: 删除某一页的笔记

    func testDeleteNotesOnPageRemovesOnlyThatPage() {
        state.notes = [makeNote(page: 2, text: "第二页"),
                       makeNote(page: 2, text: "第二页·第二条"),
                       makeNote(page: 5, text: "第五页")]

        let removed = state.deleteNotes(onPage: 2)

        XCTAssertEqual(removed, 2)
        XCTAssertEqual(state.notes.count, 1)
        XCTAssertEqual(state.notes.first?.pageNumber, 5, "其它页的笔记必须原样保留")
        XCTAssertTrue(state.isDirty, "删除后需要写回 .lumora（自动保存会被触发）")
    }

    func testDeleteNotesOnEmptyPageIsNoOp() {
        state.notes = [makeNote(page: 2, text: "x")]
        state.isDirty = false

        XCTAssertEqual(state.deleteNotes(onPage: 7), 0)
        XCTAssertEqual(state.notes.count, 1)
        XCTAssertFalse(state.isDirty, "没有可删内容时不应弄脏文档")
    }

    func testDeleteNoteByID() {
        let keep = makeNote(page: 3, text: "留着")
        let drop = makeNote(page: 3, text: "删掉")
        state.notes = [keep, drop]

        state.deleteNote(drop.id)

        XCTAssertEqual(state.notes.map(\.id), [keep.id])
        XCTAssertTrue(state.isDirty)
    }

    func testDeletingTheNoteBeingEditedClosesThePanel() {
        let note = makeNote(page: 4, text: "正在进行", annotationId: "ann-4")
        state.notes = [note]
        state.openNotePanel(annotationID: "ann-4", page: 4)
        XCTAssertEqual(state.notePanelPhase, .open)

        state.deleteNotes(onPage: 4)

        XCTAssertTrue(state.notes.isEmpty)
        XCTAssertNil(state.notePanel, "面板里正在编辑的笔记被删掉后必须关闭面板，避免再写回来")
        XCTAssertEqual(state.notePanelPhase, .hidden)
    }

    // MARK: .lumora 同步

    func testDeletionIsWrittenIntoTheLumoraPayload() throws {
        let pdf = FileManager.default.temporaryDirectory
            .appendingPathComponent("note-delete-\(UUID().uuidString).pdf")
        let repo = NotesRepository.shared
        defer { repo.delete(for: pdf) }

        state.notes = [makeNote(page: 2, text: "会被删除"),
                       makeNote(page: 6, text: "留下")]
        state.deleteNotes(onPage: 2)

        XCTAssertTrue(repo.saveSynchronously(state.makeNotesFile(), for: pdf))
        let loaded = try XCTUnwrap(repo.load(for: pdf))
        XCTAssertEqual(loaded.notes.map(\.content), ["留下"],
                       ".lumora 文件里只剩没被删除的笔记")
    }

    // MARK: 当天首次进入的占位提示

    private func tempDefaults() -> UserDefaults {
        let suite = "lumora.tests.hint.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        return d
    }

    func testHintShowsOncePerDay() {
        let defaults = tempDefaults()
        // 固定在同一中午，避免「当天 +1 小时」跨天导致测试随运行时刻抖动。
        let today = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        let tomorrow = today.addingTimeInterval(86_400)

        XCTAssertTrue(NotePanelHint.shouldShow(now: today, defaults: defaults),
                      "当天第一次进来应显示提示")
        NotePanelHint.markShown(now: today, defaults: defaults)
        XCTAssertFalse(NotePanelHint.shouldShow(now: today.addingTimeInterval(3600), defaults: defaults),
                       "同一天内不再重复出现")
        XCTAssertTrue(NotePanelHint.shouldShow(now: tomorrow, defaults: defaults),
                      "第二天重新出现一次")
    }

    func testHintTextMatchesTheRequestedCopy() {
        XCTAssertEqual(NotePanelHint.placeholder, "笔记自动保存 · 按Esc键可退出笔记")
    }
}
