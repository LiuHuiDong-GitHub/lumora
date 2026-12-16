import XCTest
import PDFKit
@testable import LumoraCore

/// Visual (image/formula) region indexing + GPT Vision structured result.
@MainActor
final class VisionIndexTests: XCTestCase {

    func testImageRegionsScanDoesNotCrash() throws {
        let data = try XCTUnwrap(SampleDocumentFactory.makePDF(pageCount: 1))
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let service = PDFKitDocumentService()
        service.document = doc
        let page = try XCTUnwrap(doc.page(at: 0))
        // Must walk the content stream / render without crashing; may be empty.
        let regions = service.imageRegions(for: page)
        for r in regions {
            XCTAssertTrue(r.width > 0 && r.height > 0)
            XCTAssertTrue((0...1).contains(r.x) && (0...1).contains(r.y))
        }
    }

    func testVisionResultParsesJSON() throws {
        let json = #"{"ocr":"E=mc²","latex":"E=mc^2","semantics":"质能方程","isFormula":true}"#
        let r = try XCTUnwrap(VisionResult.parse(json))
        XCTAssertEqual(r.latex, "E=mc^2")
        XCTAssertTrue(r.isFormula)
        XCTAssertTrue(r.storedText.contains("LaTeX"))
    }

    func testVisionResultFallbackToPlainText() throws {
        let r = try XCTUnwrap(VisionResult.parse("质能方程 E=mc^2"))
        XCTAssertFalse(r.isFormula, "no latex → not a formula")
        XCTAssertEqual(r.ocr, "质能方程 E=mc^2")
    }

    func testChunkVisualFieldsBackwardCompatible() throws {
        let legacy = #"{"id":"c","pageNumber":1,"section":"s","kind":"text","text":"hi","createdAt":"t"}"#
            .data(using: .utf8)!
        let chunk = try JSONDecoder().decode(PDFChunk.self, from: legacy)
        XCTAssertNil(chunk.region)
        XCTAssertNil(chunk.visionParsed)
        XCTAssertNil(chunk.visionText)
    }

    func testChunkRegionRoundTrip() throws {
        let chunk = PDFChunk(pageNumber: 2, section: "s", kind: .formula, text: "ph",
                             createdAt: "t",
                             region: ChunkRegion(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
                             visionParsed: true, visionText: "LaTeX: x^2", latex: "x^2")
        let decoded = try JSONDecoder().decode(PDFChunk.self,
                                               from: JSONEncoder().encode(chunk))
        XCTAssertEqual(decoded.region, chunk.region)
        XCTAssertEqual(decoded.visionParsed, true)
        XCTAssertEqual(decoded.latex, "x^2")
        XCTAssertEqual(decoded.effectiveText, "LaTeX: x^2")
    }

    func testSearchSkipsUnparsedVisuals() {
        let parsed = PDFChunk(pageNumber: 1, section: "s", kind: .formula, text: "ph",
                              createdAt: "t", visionParsed: true, visionText: "监督学习公式")
        let unparsed = PDFChunk(pageNumber: 1, section: "s", kind: .image, text: "待解析",
                                createdAt: "t",
                                region: ChunkRegion(x: 0, y: 0, width: 1, height: 1),
                                visionParsed: false)
        let results = ReaderState.ragSearch(in: [parsed, unparsed], query: "监督学习", limit: 5)
        XCTAssertEqual(results.map(\.id), [parsed.id],
                       "un-parsed visuals must not leak placeholder into context")
    }
}
