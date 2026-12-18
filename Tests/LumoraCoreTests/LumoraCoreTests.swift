import XCTest
import PDFKit
@testable import LumoraCore

final class LumoraCoreTests: XCTestCase {

    // MARK: Notes file round-trip

    func testNotesFileRoundTrip() throws {
        let ann = Annotation(pageNumber: 3, kind: .ink,
                             strokes: [Stroke(points: [Point(x: 0.1, y: 0.2), Point(x: 0.3, y: 0.4)],
                                              colorHex: "#007AFF", lineWidth: 2.5)],
                             anchor: Point(x: 0.3, y: 0.4),
                             createdAt: "2026-01-01T00:00:00Z")
        let note = Note(pageNumber: 3, annotationId: ann.id, content: "重要",
                        source: .keyboard, createdAt: "2026-01-01T00:00:00Z",
                        updatedAt: "2026-01-01T00:00:00Z")
        let file = LumoraNotesFile(pdfFileName: "a.pdf", pdfFilePath: "/tmp/a.pdf",
                                   pdfPageCount: 10, isScanned: false,
                                   outline: ReaderState.sampleOutline, ocrTextByPage: [:],
                                   annotations: [ann], notes: [note], bookmarks: [],
                                   aiConversations: [], createdAt: "x", updatedAt: "y")

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("lumora")
        defer { try? FileManager.default.removeItem(at: url) }

        try NotesStore.save(file, to: url)
        let loaded = try NotesStore.load(from: url)
        XCTAssertEqual(loaded.pdfFileName, "a.pdf")
        XCTAssertEqual(loaded.annotations.count, 1)
        XCTAssertEqual(loaded.annotations.first?.strokes.first?.points.count, 2)
        XCTAssertEqual(loaded.notes.first?.content, "重要")
    }

    // MARK: Point clamping

    func testPointClamped() {
        XCTAssertEqual(Point(x: -0.5, y: 1.8).clamped(), Point(x: 0, y: 1))
        XCTAssertEqual(Point(x: 0.5, y: 0.5).clamped(), Point(x: 0.5, y: 0.5))
    }

    // MARK: Auto-save repository

    func testNotesRepositoryRoundTrip() throws {
        let pdf = FileManager.default.temporaryDirectory
            .appendingPathComponent("repo-\(UUID().uuidString).pdf")
        let repo = NotesRepository.shared
        defer { repo.delete(for: pdf) }

        let note = Note(pageNumber: 1, annotationId: nil, content: "自动保存",
                        source: .keyboard, createdAt: "x", updatedAt: "y")
        let file = LumoraNotesFile(pdfFileName: pdf.lastPathComponent, pdfFilePath: pdf.path,
                                   pdfPageCount: 3, isScanned: false,
                                   outline: [], ocrTextByPage: [:],
                                   annotations: [], notes: [note], bookmarks: [],
                                   aiConversations: [], createdAt: "x", updatedAt: "y")

        XCTAssertFalse(repo.hasNotes(for: pdf))
        XCTAssertTrue(repo.saveSynchronously(file, for: pdf))
        XCTAssertTrue(repo.hasNotes(for: pdf))
        let loaded = try XCTUnwrap(repo.load(for: pdf))
        XCTAssertEqual(loaded.notes.first?.content, "自动保存")
        // Path-hash key is stable for the same PDF.
        XCTAssertEqual(repo.url(for: pdf), repo.url(for: pdf))
    }

    @MainActor
    func testAutosaveNoOpWithoutFileURL() {
        let state = ReaderState.shared
        state.loadSample()
        state.notes = [Note(pageNumber: 1, annotationId: nil, content: "x",
                            source: .keyboard, createdAt: "x", updatedAt: "y")]
        state.isDirty = true
        XCTAssertFalse(state.saveNotesToDisk())   // the sample has no file URL
        state.flushAutosave()                      // must not crash / write
    }

    // MARK: SearchResult identity

    func testSearchResultIdentity() {
        let a = SearchResult(pageNumber: 4, snippet: "x")
        let b = SearchResult(pageNumber: 4, snippet: "y")
        XCTAssertEqual(a.id, 4)
        XCTAssertEqual(a.id, b.id)   // identity keyed by page, not snippet
    }

    // MARK: Sample document

    func testSampleDocumentGeneratesPDF() throws {
        let data = try XCTUnwrap(SampleDocumentFactory.makePDF(pageCount: 8))
        let doc = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(doc.pageCount, 8)
        // Text is real & selectable → search works & not flagged as scanned.
        XCTAssertTrue(doc.findString("机器学习", withOptions: .caseInsensitive).count >= 1)
    }

    // MARK: Reader state machine

    @MainActor
    func testLoadSamplePopulatesState() {
        let state = ReaderState.shared
        state.loadSample()
        XCTAssertEqual(state.pageCount, 8)
        XCTAssertTrue(state.hasDocument)
        XCTAssertFalse(state.outline.isEmpty)
        // Sample seeds a bookmark on page 3 and a note on page 2 → markers set.
        state.updateOutlineMarkers()
        let all = state.outline.flatMap { $0.flattened() }
        XCTAssertTrue(all.contains { $0.pageNumber == 3 && $0.hasBookmark })
        XCTAssertTrue(all.contains { $0.pageNumber == 2 && $0.hasNote })
    }

    @MainActor
    func testNavigationTokenDoesNotCollideOnScroll() {
        let state = ReaderState.shared
        state.loadSample()
        let firstToken = state.navigation?.id
        state.syncVisiblePage(5)          // simulated scroll
        XCTAssertEqual(state.currentPage, 5)
        XCTAssertEqual(state.navigation?.id, firstToken) // scroll must NOT create a request
        state.navigate(to: 2)             // explicit jump
        XCTAssertEqual(state.currentPage, 2)
        XCTAssertNotEqual(state.navigation?.id, firstToken)
    }

    @MainActor
    func testToolVisibilityCanBeRestored() {
        let state = ReaderState.shared
        state.setToolVisible(.draw, false)
        XCTAssertFalse(state.isToolVisible(.draw))
        state.setToolVisible(.draw, true)  // re-enable must work (old bug: impossible)
        XCTAssertTrue(state.isToolVisible(.draw))
    }

    // MARK: AI panel — history & new conversation

    @MainActor
    func testStartNewConversationPreservesHistory() {
        let state = ReaderState.shared
        let now = "2026-01-01T00:00:00Z"
        let old = AIConversation(title: "旧会话",
                                 messages: [AIMessage(role: .user, content: "hi", timestamp: now)],
                                 createdAt: now, updatedAt: now)
        state.conversations = [old]
        state.currentConversationID = old.id

        state.startNewConversation()

        XCTAssertEqual(state.conversations.count, 2)          // old kept + new
        XCTAssertEqual(state.conversations[0].id, old.id)     // history intact
        XCTAssertEqual(state.currentConversationID, state.conversations[1].id)
        XCTAssertEqual(state.aiPanelMode, .bottom)            // opens middle-bottom

        // Selecting an earlier thread brings it back.
        state.selectConversation(old.id)
        XCTAssertEqual(state.currentConversationID, old.id)
    }

    @MainActor
    func testNewConversationReusesBlankSession() {
        let state = ReaderState.shared
        state.conversations = []
        state.currentConversationID = nil
        state.startNewConversation()
        XCTAssertEqual(state.conversations.count, 1)
        state.startNewConversation()                          // already blank → reused
        XCTAssertEqual(state.conversations.count, 1)
    }

    // MARK: Text tool

    @MainActor
    func testTextAnnotationLifecycle() {
        let state = ReaderState.shared
        state.annotations = []
        state.editingTextAnnotationID = nil
        state.textColorHex = "#007AFF"
        state.textSize = 18

        let ann = state.addTextAnnotation(page: 2, anchor: Point(x: 0.3, y: 0.4))

        XCTAssertEqual(ann.kind, .text)
        XCTAssertEqual(ann.pageNumber, 2)
        XCTAssertEqual(state.editingTextAnnotationID, ann.id)   // enters edit mode
        XCTAssertEqual(state.textAnnotations(onPage: 2).count, 1)
        XCTAssertEqual(ann.textColorHex, "#007AFF")             // style captured
        XCTAssertEqual(ann.textSize, 18)

        state.updateTextAnnotation(id: ann.id, text: "重点：监督学习")
        XCTAssertEqual(state.annotations.first(where: { $0.id == ann.id })?.text, "重点：监督学习")
        XCTAssertTrue(state.isDirty)

        // Empty boxes are cleaned up.
        let blank = state.addTextAnnotation(page: 2, anchor: Point(x: 0.5, y: 0.5))
        state.deleteTextAnnotationIfEmpty(id: blank.id)
        XCTAssertNil(state.annotations.first(where: { $0.id == blank.id }))
    }

    @MainActor
    func testDeletingEditingTextClearsEditState() {
        let state = ReaderState.shared
        state.annotations = []
        let ann = state.addTextAnnotation(page: 1, anchor: Point(x: 0.1, y: 0.1), text: "x")
        XCTAssertEqual(state.editingTextAnnotationID, ann.id)
        state.deleteAnnotation(ann.id)
        XCTAssertNil(state.editingTextAnnotationID)
    }

    // MARK: Appearance theme

    func testChromeThemeRenamedToDarkGray() {
        XCTAssertEqual(BackgroundTheme.chrome.displayName, "暗灰")
    }
}
