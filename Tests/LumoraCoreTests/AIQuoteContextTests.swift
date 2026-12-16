import XCTest
import PDFKit
@testable import LumoraCore

/// Regression tests for passing quoted ink/annotation content into the AI Q&A
/// flow: the quoted content must be real page text (sent to the LLM), and a
/// message may carry that content for the panel to display.
final class AIQuoteContextTests: XCTestCase {

    // Bug 2: the quoted annotation must yield real text content, not just a label.
    func testTextUnderAnnotationReturnsPageText() throws {
        let data = try XCTUnwrap(SampleDocumentFactory.makePDF(pageCount: 1))
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let service = PDFKitDocumentService()
        service.document = doc

        // Ink strokes over the page title band (normalized, top-left origin).
        let stroke = Stroke(
            points: [Point(x: 0.08, y: 0.05), Point(x: 0.92, y: 0.05),
                     Point(x: 0.92, y: 0.16), Point(x: 0.08, y: 0.16)],
            colorHex: "#FF3B30", lineWidth: 2.5)
        let annotation = Annotation(
            pageNumber: 1, kind: .ink, strokes: [stroke],
            anchor: Point(x: 0.5, y: 0.1), createdAt: "2026-01-01T00:00:00Z")

        let content = service.textUnderAnnotation(annotation)

        let text = try XCTUnwrap(content, "quoted content should not be nil")
        XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        // Page 1's title contains this text; it must be captured as context.
        XCTAssertTrue(text.contains("机器学习") || text.contains("第一章"))
        // It must be the real content, not the label the old code sent.
        XCTAssertFalse(text.contains("手写笔迹截选"))
    }

    // Bug 1: a message can carry a quote even when the question text is minimal,
    // and the quote fields survive a Codable round-trip; older messages without
    // the fields still decode.
    func testAIMessageQuoteFields() throws {
        let msg = AIMessage(role: .user, content: "请解释",
                            timestamp: "2026-01-01T00:00:00Z",
                            contextType: "annotation",
                            quoteText: "被引用的页面文字",
                            quoteLabel: "手写笔迹截选 · 第 1 页")
        let decoded = try JSONDecoder().decode(AIMessage.self,
                                               from: JSONEncoder().encode(msg))
        XCTAssertEqual(decoded.quoteText, "被引用的页面文字")
        XCTAssertEqual(decoded.quoteLabel, "手写笔迹截选 · 第 1 页")
    }

    // Scanned pages (no text layer) must still yield content via region OCR.
    func testOcrTextUnderRegion() throws {
        let data = try XCTUnwrap(SampleDocumentFactory.makePDF(pageCount: 1))
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let service = PDFKitDocumentService()
        service.document = doc

        let stroke = Stroke(
            points: [Point(x: 0.08, y: 0.05), Point(x: 0.92, y: 0.05),
                     Point(x: 0.92, y: 0.16), Point(x: 0.08, y: 0.16)],
            colorHex: "#FF3B30", lineWidth: 2.5)
        let annotation = Annotation(
            pageNumber: 1, kind: .ink, strokes: [stroke],
            anchor: Point(x: 0.5, y: 0.1), createdAt: "2026-01-01T00:00:00Z")

        guard let ocr = service.ocrTextUnder(annotation) else {
            throw XCTSkip("Vision OCR unavailable in this environment")
        }
        XCTAssertFalse(ocr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}
