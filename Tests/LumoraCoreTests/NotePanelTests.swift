import XCTest
@testable import LumoraCore

/// Geometry + lifecycle of the floating note panel: move / corner-resize maths,
/// window clamping, the genie phases, and the "never save empty data" rule.
@MainActor
final class NotePanelTests: XCTestCase {

    private let state = ReaderState.shared
    private let bounds = CGSize(width: 1000, height: 800)

    override func setUp() async throws {
        state.notes = []
        state.closeNotePanel()
        state.notePanelFrame = .default
        state.isDirty = false
    }

    override func tearDown() async throws {
        state.notes = []
        state.closeNotePanel()
        state.notePanelFrame = .default
        state.isDirty = false
    }

    // MARK: Geometry

    func testClampKeepsPanelInsideTheWindow() {
        let far = NotePanelFrame(x: 5000, y: -400, width: 620, height: 500)
        let c = far.clamped(in: bounds)
        XCTAssertGreaterThanOrEqual(c.x, NotePanelFrame.edgeMargin)
        XCTAssertGreaterThanOrEqual(c.y, NotePanelFrame.edgeMargin)
        XCTAssertLessThanOrEqual(c.x + c.width, Double(bounds.width) - NotePanelFrame.edgeMargin + 0.001)
        XCTAssertLessThanOrEqual(c.y + c.height, Double(bounds.height) - NotePanelFrame.edgeMargin + 0.001)
    }

    func testClampEnforcesMinimumSize() {
        let tiny = NotePanelFrame(x: 100, y: 100, width: 20, height: 10)
        let c = tiny.clamped(in: bounds)
        XCTAssertEqual(c.width, NotePanelFrame.minWidth, accuracy: 0.001)
        XCTAssertEqual(c.height, NotePanelFrame.minHeight, accuracy: 0.001)
    }

    func testClampShrinksPanelBiggerThanTheWindow() {
        let huge = NotePanelFrame(x: 0, y: 0, width: 4000, height: 3000)
        let c = huge.clamped(in: bounds)
        XCTAssertLessThanOrEqual(c.width, Double(bounds.width))
        XCTAssertLessThanOrEqual(c.height, Double(bounds.height))
    }

    func testCenteredPanelFitsInside() {
        let c = NotePanelFrame.centered(in: bounds)
        XCTAssertTrue(c.rect.minX >= 0 && c.rect.minY >= 0)
        XCTAssertLessThanOrEqual(c.rect.maxX, bounds.width)
        XCTAssertLessThanOrEqual(c.rect.maxY, bounds.height)
        XCTAssertEqual(c.rect.midX, bounds.width / 2, accuracy: 1)
        XCTAssertEqual(c.rect.midY, bounds.height / 2, accuracy: 1)
    }

    func testMoveFollowsThePointerAndStaysInside() {
        let start = NotePanelFrame(x: 100, y: 100, width: 500, height: 400)
        let moved = start.moved(dx: 60, dy: -40, in: bounds)
        XCTAssertEqual(moved.x, 160, accuracy: 0.001)
        XCTAssertEqual(moved.y, 60, accuracy: 0.001)

        // Dragging past the edge stops at the window border.
        let pushed = start.moved(dx: 5000, dy: 5000, in: bounds)
        XCTAssertLessThanOrEqual(pushed.rect.maxX, bounds.width)
        XCTAssertLessThanOrEqual(pushed.rect.maxY, bounds.height)
    }

    func testResizeFromBottomTrailingGrowsAwayFromTopLeading() {
        let start = NotePanelFrame(x: 100, y: 100, width: 500, height: 400)
        let r = start.resized(.bottomTrailing, dx: 80, dy: 50, in: bounds)
        XCTAssertEqual(r.x, 100, accuracy: 0.001)
        XCTAssertEqual(r.y, 100, accuracy: 0.001)
        XCTAssertEqual(r.width, 580, accuracy: 0.001)
        XCTAssertEqual(r.height, 450, accuracy: 0.001)
    }

    func testResizeFromTopLeadingMovesOriginOnly() {
        let start = NotePanelFrame(x: 100, y: 100, width: 500, height: 400)
        let r = start.resized(.topLeading, dx: 60, dy: 40, in: bounds)
        XCTAssertEqual(r.x, 160, accuracy: 0.001)
        XCTAssertEqual(r.y, 140, accuracy: 0.001)
        XCTAssertEqual(r.width, 440, accuracy: 0.001)
        XCTAssertEqual(r.height, 360, accuracy: 0.001)
        // Bottom-right corner is anchored.
        XCTAssertEqual(r.rect.maxX, start.rect.maxX, accuracy: 0.001)
        XCTAssertEqual(r.rect.maxY, start.rect.maxY, accuracy: 0.001)
    }

    func testResizeNeverGoesBelowMinimumSize() {
        let start = NotePanelFrame(x: 100, y: 100, width: 420, height: 320)
        let r = start.resized(.topLeading, dx: 900, dy: 900, in: bounds)
        XCTAssertEqual(r.width, NotePanelFrame.minWidth, accuracy: 0.001)
        XCTAssertEqual(r.height, NotePanelFrame.minHeight, accuracy: 0.001)
        // Origin still keeps the anchored opposite corner.
        XCTAssertEqual(r.rect.maxX, start.rect.maxX, accuracy: 0.001)
        XCTAssertEqual(r.rect.maxY, start.rect.maxY, accuracy: 0.001)
    }

    func testResizeStopsAtWindowBounds() {
        let start = NotePanelFrame(x: 600, y: 500, width: 380, height: 280)
        let r = start.resized(.bottomTrailing, dx: 5000, dy: 5000, in: bounds)
        XCTAssertLessThanOrEqual(r.rect.maxX, bounds.width)
        XCTAssertLessThanOrEqual(r.rect.maxY, bounds.height)
    }

    // MARK: Lifecycle

    func testOpenAndMinimisePhases() {
        state.openNotePanel(annotationID: "ann-1", page: 3)
        XCTAssertEqual(state.notePanelPhase, .open)
        XCTAssertEqual(state.notePanel?.pageNumber, 3)

        state.requestCloseNotePanel()
        XCTAssertEqual(state.notePanelPhase, .minimizing, "Esc / outside click starts the genie")

        state.closeNotePanel()
        XCTAssertNil(state.notePanel)
        XCTAssertEqual(state.notePanelPhase, .hidden)
    }

    func testPageMarkerOpensPageAnchoredPanel() {
        state.openNotesPanel(page: 7)
        XCTAssertEqual(state.notePanel, NotePanelTarget(annotationID: NotePanelTarget.pageAnchor(7), pageNumber: 7))
    }

    func testFrameChangesMarkTheDocumentDirty() {
        state.isDirty = false
        state.updateNotePanelFrame(NotePanelFrame(x: 120, y: 90, width: 600, height: 480), bounds: bounds)
        XCTAssertTrue(state.isDirty, "size / position must reach the .lumora file")
        XCTAssertEqual(state.notePanelFrame.x, 120, accuracy: 0.001)
    }

    func testPanelFrameRoundTripsThroughTheLumoraFile() {
        let frame = NotePanelFrame(x: 210, y: 130, width: 540, height: 430)
        state.updateNotePanelFrame(frame, bounds: bounds)
        let file = state.makeNotesFile()
        XCTAssertEqual(file.notePanelFrame, frame)

        state.notePanelFrame = .default
        state.applyNotesFile(file)
        XCTAssertEqual(state.notePanelFrame, frame, "panel reopens where the user left it")
    }

    // MARK: Auto-save rules

    func testEmptyDraftIsNeverSaved() {
        let target = NotePanelTarget(annotationID: "ann-1", pageNumber: 2)
        state.isDirty = false
        let note = state.upsertNotePanel(target: target, content: "   \n ", source: .keyboard,
                                         imageBase64s: [], strokes: [])
        XCTAssertNil(note)
        XCTAssertTrue(state.notes.isEmpty, "no empty note is written")
        XCTAssertFalse(state.isDirty)
    }

    func testTypedTextIsSavedAutomatically() {
        let target = NotePanelTarget(annotationID: "ann-1", pageNumber: 2)
        let note = state.upsertNotePanel(target: target, content: "平衡态需要零导数",
                                         source: .keyboard, imageBase64s: [], strokes: [])
        XCTAssertEqual(note?.content, "平衡态需要零导数")
        XCTAssertEqual(state.notes.count, 1)
        XCTAssertTrue(state.isDirty)
    }

    func testInkOnlyDraftIsSaved() {
        let target = NotePanelTarget(annotationID: "ann-2", pageNumber: 4)
        let stroke = Stroke(points: [Point(x: 0.1, y: 0.2), Point(x: 0.3, y: 0.4)],
                            colorHex: "#202020", lineWidth: 2)
        let note = state.upsertNotePanel(target: target, content: nil, source: .applePencil,
                                         imageBase64s: nil, strokes: [stroke])
        XCTAssertEqual(note?.handwritingStrokes.count, 1)
        XCTAssertEqual(state.notes.count, 1)
    }

    func testImageOnlyDraftIsSaved() {
        let target = NotePanelTarget(annotationID: "ann-3", pageNumber: 5)
        let note = state.upsertNotePanel(target: target, content: nil, source: .photoUpload,
                                         imageBase64s: ["aGVsbG8="], strokes: nil)
        XCTAssertEqual(note?.imageDataBase64s, ["aGVsbG8="])
        XCTAssertEqual(note?.imageDataBase64, "aGVsbG8=")
    }

    func testSecondSaveUpdatesTheSameNoteInsteadOfDuplicating() {
        let target = NotePanelTarget(annotationID: "ann-1", pageNumber: 2)
        _ = state.upsertNotePanel(target: target, content: "第一版", source: .keyboard,
                                  imageBase64s: [], strokes: [])
        _ = state.upsertNotePanel(target: target, content: "第二版", source: .keyboard,
                                  imageBase64s: [], strokes: [])
        XCTAssertEqual(state.notes.count, 1)
        XCTAssertEqual(state.notes.first?.content, "第二版")
    }

    func testClearingAllContentRemovesTheNote() {
        let target = NotePanelTarget(annotationID: "ann-1", pageNumber: 2)
        _ = state.upsertNotePanel(target: target, content: "有内容", source: .keyboard,
                                  imageBase64s: [], strokes: [])
        XCTAssertEqual(state.notes.count, 1)

        _ = state.upsertNotePanel(target: target, content: "", source: .keyboard,
                                  imageBase64s: [], strokes: [])
        XCTAssertTrue(state.notes.isEmpty, "empty data must not be kept")
    }

    func testPageMarkerReusesThePagesInkNote() {
        // A note created from an ink annotation…
        let inkTarget = NotePanelTarget(annotationID: "ann-9", pageNumber: 6)
        _ = state.upsertNotePanel(target: inkTarget, content: "笔迹旁的笔记",
                                  source: .keyboard, imageBase64s: [], strokes: [])

        // …is the one the right-edge marker opens, with no duplicate created.
        let pageTarget = NotePanelTarget(annotationID: NotePanelTarget.pageAnchor(6), pageNumber: 6)
        XCTAssertEqual(state.noteDraft(for: pageTarget)?.content, "笔迹旁的笔记")

        _ = state.upsertNotePanel(target: pageTarget, content: "更新后的笔记",
                                  source: .keyboard, imageBase64s: [], strokes: [])
        XCTAssertEqual(state.notes.count, 1)
        XCTAssertEqual(state.notes.first?.content, "更新后的笔记")
    }

    func testNoteDraftIsNilForAFreshPage() {
        let target = NotePanelTarget(annotationID: NotePanelTarget.pageAnchor(42), pageNumber: 42)
        XCTAssertNil(state.noteDraft(for: target))
    }
}
