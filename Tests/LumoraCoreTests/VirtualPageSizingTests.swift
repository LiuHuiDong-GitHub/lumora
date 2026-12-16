import XCTest
import PDFKit
@testable import LumoraCore

/// 虚拟页高度 = 内容最后一行（不留空白段），以及顶栏双击行为跟随系统偏好。
@MainActor
final class VirtualPageSizingTests: XCTestCase {

    private let state = ReaderState.shared
    private var tempDir: URL!

    override func setUp() async throws {
        state.loadSample()          // 真实的 PDFDocument 作为书页来源
        StudyGuideCenter.shared.documentClosed()
        state.virtualPageContentHeight = 0
    }

    override func tearDown() async throws {
        StudyGuideCenter.shared.documentClosed()
        state.virtualPageContentHeight = 0
        state.closeDocument()
    }

    private func installDeck(cardCount: Int = 4) {
        var cards: [StudyCard] = [
            StudyCard(kind: .preStudy, title: "前置训练", prompt: "复习导数。")
        ]
        for i in 0..<cardCount {
            cards.append(StudyCard(kind: .question, title: "题目 \(i + 1)", level: 1,
                                   chapter: "第 1 章", prompt: "说明一下。",
                                   questionKind: .shortAnswer))
        }
        let deck = StudyGuideDoc(bookFileName: "sizing.pdf", subject: "微积分",
                                 isMathBook: true, firstChapterPage: 1, cards: cards,
                                 generatedAt: "2026-01-01T00:00:00Z",
                                 updatedAt: "2026-01-01T00:00:00Z")
        StudyGuideCenter.shared.installDeck(deck, pdfURL: nil)
        state.rebuildDisplayDocument()
    }

    private var pageHeight: CGFloat {
        max(1, state.pdfService?.document?.page(at: 0)?.bounds(for: .mediaBox).height ?? 792)
    }

    // MARK: 以最后一行字作为虚拟页底部线

    func testMeasuredContentHeightTrimsTheVirtualPage() {
        installDeck()
        // 测量前：注入页按估算高度撑开（保证不被裁切）。
        XCTAssertGreaterThan(state.virtualPageSize.height, pageHeight,
                             "未测量时应先给足高度")

        let measured: CGFloat = 900
        state.updateVirtualPageContentHeight(measured)

        XCTAssertEqual(state.virtualPageSize.height, measured, accuracy: 0.51,
                       "虚拟页高度应等于实测内容高度（最后一行字即页底）")
        XCTAssertEqual(state.virtualPageSize.width,
                       state.pdfService?.document?.page(at: 0)?.bounds(for: .mediaBox).width ?? 0,
                       accuracy: 0.51, "宽度仍与书页一致")
    }

    func testMeasuredHeightNeverCollapsesThePage() {
        installDeck()
        state.updateVirtualPageContentHeight(40)
        XCTAssertGreaterThanOrEqual(state.virtualPageSize.height, pageHeight * 0.5,
                                    "再短的 deck 也不会把虚拟页压成一条缝")
    }

    func testTinyMeasurementChangesDoNotRebuild() {
        installDeck()
        state.updateVirtualPageContentHeight(900)
        let doc = state.displayDocument
        // 抖动（<6pt）不应触发重建，避免“测量→重建→测量”死循环。
        state.updateVirtualPageContentHeight(902)
        XCTAssertTrue(doc === state.displayDocument, "小于阈值的抖动不重建")
        state.updateVirtualPageContentHeight(1200)
        XCTAssertFalse(doc === state.displayDocument, "明显变化需要重建")
    }

    func testDocumentCloseResetsTheMeasurement() {
        installDeck()
        state.updateVirtualPageContentHeight(900)
        XCTAssertGreaterThan(state.virtualPageContentHeight, 0)
        state.closeDocument()
        XCTAssertEqual(state.virtualPageContentHeight, 0, "换文档后重新测量")
    }

    // MARK: 双击顶栏 = 系统偏好

    func testDoubleClickTitleBarFollowsSystemPreference() {
        XCTAssertEqual(TitleBarDoubleClickAction.forSystemPreference(nil), .zoom)
        XCTAssertEqual(TitleBarDoubleClickAction.forSystemPreference("Maximize"), .zoom)
        XCTAssertEqual(TitleBarDoubleClickAction.forSystemPreference("Minimize"), .minimize)
        XCTAssertEqual(TitleBarDoubleClickAction.forSystemPreference("None"), .nothing)
        XCTAssertEqual(TitleBarDoubleClickAction.forSystemPreference("whatever"), .zoom)

        let defaults = UserDefaults(suiteName: "lumora.tests.titlebar.\(UUID().uuidString)")!
        XCTAssertEqual(TitleBarDoubleClickAction.from(defaults: defaults), .zoom,
                       "未设置时默认缩放（与系统默认一致）")
        defaults.set("Minimize", forKey: TitleBarDoubleClickAction.defaultsKey)
        XCTAssertEqual(TitleBarDoubleClickAction.from(defaults: defaults), .minimize)
    }
}
