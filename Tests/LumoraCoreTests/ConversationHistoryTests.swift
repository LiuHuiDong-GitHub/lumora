import XCTest
@testable import LumoraCore

/// Conversation history must be deletable from the UI, and every structural
/// change (delete / new session / new question) has to mark the document dirty
/// so the debounced auto-save rewrites the matching `.lumora` payload.
@MainActor
final class ConversationHistoryTests: XCTestCase {

    private let state = ReaderState.shared

    override func setUp() async throws {
        state.conversations = []
        state.currentConversationID = nil
        state.isDirty = false
    }

    override func tearDown() async throws {
        state.conversations = []
        state.currentConversationID = nil
        state.isDirty = false
    }

    private func seed(_ titles: [String]) -> [AIConversation] {
        let convs = titles.enumerated().map { idx, title in
            AIConversation(title: title,
                           messages: [AIMessage(role: .user, content: title,
                                                timestamp: "2026-01-0\(idx + 1)T00:00:00Z")],
                           createdAt: "2026-01-0\(idx + 1)T00:00:00Z",
                           updatedAt: "2026-01-0\(idx + 1)T00:00:00Z")
        }
        state.conversations = convs
        state.currentConversationID = convs.first?.id
        return convs
    }

    func testDeleteRemovesOnlyTheTargetedConversation() {
        let convs = seed(["A", "B", "C"])
        state.deleteConversation(convs[1].id)

        XCTAssertEqual(state.conversations.map(\.title), ["A", "C"])
        XCTAssertEqual(state.currentConversationID, convs[0].id,
                       "current thread is untouched when another one is deleted")
    }

    func testDeletingCurrentConversationFallsBackToMostRecentRemaining() {
        let convs = seed(["A", "B", "C"])
        state.currentConversationID = convs[2].id
        state.deleteConversation(convs[2].id)

        XCTAssertEqual(state.currentConversationID, convs[1].id,
                       "falls back to the most recently updated thread")
        XCTAssertEqual(state.currentConversation()?.title, "B")
    }

    func testDeletingLastConversationLeavesAnEmptyHistory() {
        let convs = seed(["only"])
        state.deleteConversation(convs[0].id)

        XCTAssertTrue(state.conversations.isEmpty)
        XCTAssertNil(state.currentConversationID)
        XCTAssertNil(state.currentConversation())
    }

    func testDeleteMarksDocumentDirtyForAutosave() {
        let convs = seed(["A", "B"])
        state.isDirty = false
        state.deleteConversation(convs[0].id)

        XCTAssertTrue(state.isDirty, "deleting history must schedule a .lumora write")
    }

    func testDeletedConversationIsGoneFromThePersistedPayload() {
        let convs = seed(["A", "B"])
        state.deleteConversation(convs[1].id)

        let payload = state.makeNotesFile()
        XCTAssertEqual(payload.aiConversations.map(\.title), ["A"],
                       ".lumora payload must not resurrect a deleted conversation")
    }

    func testDeletingUnknownIdIsANoOp() {
        _ = seed(["A"])
        state.isDirty = false
        state.deleteConversation("does-not-exist")

        XCTAssertEqual(state.conversations.count, 1)
        XCTAssertFalse(state.isDirty)
    }

    func testNewConversationMarksDirty() {
        _ = seed(["A"])
        state.currentConversationID = state.conversations[0].id
        state.isDirty = false
        state.startNewConversation()

        XCTAssertEqual(state.conversations.count, 2)
        XCTAssertTrue(state.isDirty)
    }

    func testDeletedConversationSurvivesRoundTripThroughNotesFile() {
        let convs = seed(["keep", "drop"])
        state.deleteConversation(convs[1].id)

        let file = state.makeNotesFile()
        state.conversations = []
        state.applyNotesFile(file)

        XCTAssertEqual(state.conversations.map(\.title), ["keep"])
    }
}
