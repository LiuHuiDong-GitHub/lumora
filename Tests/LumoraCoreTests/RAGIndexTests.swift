import XCTest
@testable import LumoraCore

/// RAG pipeline: paragraph chunking, keyword retrieval ranking, and persistence
/// of the structured index inside the `.lumora` file (with backward compat).
@MainActor
final class RAGIndexTests: XCTestCase {

    func testParagraphsSplitBlankLineAndLength() {
        let long = String(repeating: "机器学习", count: 300)   // 1200 chars, no blanks
        let text = "第一段是足够长度的一段正文内容。\n\n" + long
        let chunks = PDFKitDocumentService.paragraphs(from: text)
        XCTAssertGreaterThanOrEqual(chunks.count, 2, "blank line + length should both split")
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 460 })
        XCTAssertTrue(chunks.allSatisfy { !$0.isEmpty })
    }

    func testRagSearchRanksRelevantChunk() {
        let a = PDFChunk(pageNumber: 1, section: "第一章", kind: .text,
                         text: "监督学习是机器学习的一个分支，需要标注数据。", createdAt: "t")
        let b = PDFChunk(pageNumber: 2, section: "第二章", kind: .text,
                         text: "线性回归使用最小二乘法拟合直线。", createdAt: "t")
        let results = ReaderState.ragSearch(in: [a, b], query: "什么是监督学习", limit: 5)
        XCTAssertEqual(results.first?.id, a.id)
    }

    func testRagSearchEmptyQuery() {
        let a = PDFChunk(pageNumber: 1, section: "x", kind: .text, text: "内容", createdAt: "t")
        XCTAssertTrue(ReaderState.ragSearch(in: [a], query: "   ", limit: 5).isEmpty)
    }

    func testLumoraFileChunksRoundTripAndBackwardCompat() throws {
        let chunk = PDFChunk(pageNumber: 3, section: "第三章", kind: .text,
                             text: "神经网络基础", createdAt: "t")
        let file = LumoraNotesFile(
            pdfFileName: "a.pdf", pdfFilePath: "/tmp/a.pdf", pdfPageCount: 10,
            isScanned: false, outline: [], ocrTextByPage: [:], annotations: [],
            notes: [], bookmarks: [], aiConversations: [], chunks: [chunk],
            createdAt: "x", updatedAt: "y")
        let decoded = try JSONDecoder().decode(LumoraNotesFile.self,
                                               from: JSONEncoder().encode(file))
        XCTAssertEqual(decoded.chunks?.count, 1)
        XCTAssertEqual(decoded.chunks?.first?.text, "神经网络基础")

        // An older .lumora file with no `chunks` key must still decode.
        let legacy = """
        {"schemaVersion":1,"appVersion":"1.0.0","pdfFileName":"a.pdf","pdfPageCount":1,
         "isScanned":false,"outline":[],"ocrTextByPage":{},"annotations":[],"notes":[],
         "bookmarks":[],"aiConversations":[],"createdAt":"x","updatedAt":"y"}
        """.data(using: .utf8)!
        let old = try JSONDecoder().decode(LumoraNotesFile.self, from: legacy)
        XCTAssertNil(old.chunks)
    }
}
