import XCTest
@testable import LumoraCore

/// 虚拟页（AI 导学 deck）与页间隙交互的回归测试：
/// - 所有虚拟页合并成 **一张连续长页**（页与页之间没有间隙）
/// - 页间隙双击可在「合并 / 恢复」之间切换
/// - deck 底部只有 **一个** 提交按钮 → `submitAll()` 一次性判分
@MainActor
final class VirtualDeckTests: XCTestCase {

    private let state = ReaderState.shared
    private let center = StudyGuideCenter.shared

    override func setUp() async throws {
        state.loadSample()
        center.documentClosed()
        state.pageGapsCollapsed = false
    }

    override func tearDown() async throws {
        center.documentClosed()
        state.pageGapsCollapsed = false
        state.closeDocument()
    }

    // MARK: Fixtures

    private func makeDeck(questionCount: Int = 4, withReport: Bool = false) -> StudyGuideDoc {
        var cards: [StudyCard] = [
            StudyCard(kind: .preStudy,
                      title: "第一章前 · 前置数学与推导训练",
                      prompt: "复习导数的定义：\n\n\\[ f'(x) = \\lim_{h \\to 0} \\frac{f(x+h)-f(x)}{h} \\]")
        ]
        for i in 1...questionCount {
            if i == 1 {
                cards.append(StudyCard(kind: .question, title: "梯度为零意味着什么？",
                                       level: 1, chapter: "第 1 章",
                                       prompt: "下列哪一项正确？",
                                       questionKind: .singleChoice,
                                       choices: [StudyChoice(text: "局部极值的必要条件"),
                                                 StudyChoice(text: "函数必然取最大值")],
                                       correctIndex: 0,
                                       explanation: "梯度为零是局部极值的必要条件，而非充分条件。"))
            } else if i == 2 {
                cards.append(StudyCard(kind: .question, title: "用一句话解释泰勒展开",
                                       level: 2, chapter: "第 1 章",
                                       prompt: "请写下你的理解。",
                                       questionKind: .shortAnswer))
            } else {
                cards.append(StudyCard(kind: .question, title: "推导一阶线性微分方程的解",
                                       level: 3, chapter: "第 2 章",
                                       prompt: "独立推导 \\( y' + p(x)y = q(x) \\) 的通解。",
                                       questionKind: .derivation))
            }
        }
        if withReport {
            cards.append(StudyCard(kind: .report, title: "数学能力诊断报告",
                                   prompt: "## 总体评价\n\n推导能力较强，计算稳定性待加强。"))
        }
        return StudyGuideDoc(bookFileName: "Lumora 示例文档.pdf", subject: "微积分",
                             isMathBook: true, firstChapterPage: 2,
                             cards: cards, generatedAt: "2026-01-01T00:00:00Z",
                             updatedAt: "2026-01-01T00:00:00Z")
    }

    private func install(_ deck: StudyGuideDoc, pdfURL: URL? = nil) {
        center.installDeck(deck, pdfURL: pdfURL)
        state.rebuildDisplayDocument()
    }

    private var pageHeight: CGFloat {
        state.pdfService?.document?.page(at: 0)?.bounds(for: .mediaBox).height ?? 792
    }

    // MARK: 虚拟页是「一张连续长页」

    func testVirtualPagesAreASingleContinuousPage() {
        install(makeDeck(questionCount: 4))
        XCTAssertEqual(state.virtualPageCount, 1, "所有虚拟页合成一张长页")
        XCTAssertEqual(state.virtualPages.count, 1)

        // Height = screens stacked (preStudy 1 + 4 questions / 3 per screen + report 0).
        let screens = 1 + Int(ceil(4.0 / 3.0))
        XCTAssertEqual(state.virtualPageSize.height,
                       Double(pageHeight) * Double(screens), accuracy: 1,
                       "长页高度 = 各屏叠加，页面之间没有额外间隙")
        XCTAssertEqual(state.virtualPageSize.width,
                       Double(state.pdfService?.document?.page(at: 0)?.bounds(for: .mediaBox).width ?? 612),
                       accuracy: 1)
    }

    func testOnlyOneBlankPageIsInjected() {
        let before = state.pdfService?.document?.pageCount ?? 0
        install(makeDeck(questionCount: 6))
        XCTAssertEqual(state.displayDocument?.pageCount, before + 1,
                       "注入 1 张长页，而不是每个虚拟页各注入一张")
    }

    func testDeckCardsAreAllOnTheSameVirtualPage() {
        let deck = makeDeck(questionCount: 5, withReport: true)
        install(deck)
        XCTAssertEqual(state.virtualPages.first?.count, deck.cards.count,
                       "所有卡片都在同一张长页里")
        // Every card maps to virtual page 0.
        for card in deck.cards {
            XCTAssertEqual(state.virtualPageIndex(containing: card.id), 0)
        }
    }

    func testDeckIsInsertedBeforeTheFirstChapter() {
        install(makeDeck())
        // The sample outline starts at page 1 (封面), so the deck goes first.
        XCTAssertEqual(state.virtualInsertIndex, 0, "虚拟长页插在正文之前")
        XCTAssertEqual(state.pdfPage(forDisplayIndex: 0), nil, "display 0 是虚拟长页")
        XCTAssertEqual(state.pdfPage(forDisplayIndex: 1), 1, "虚拟页之后回到真实第 1 页")    }

    // MARK: 页间隙双击合并 / 恢复

    func testPageGapsToggleBothWays() {
        XCTAssertFalse(state.pageGapsCollapsed, "默认保留页间距")
        let tickBefore = state.displayTick

        state.togglePageGaps()
        XCTAssertTrue(state.pageGapsCollapsed, "双击间隙 → 合并为 0 间距")
        XCTAssertGreaterThan(state.displayTick, tickBefore, "重绘刻度推进，覆盖层重新排版")

        state.togglePageGaps()
        XCTAssertFalse(state.pageGapsCollapsed, "再次双击 → 恢复间距")
    }

    // MARK: 单一提交按钮

    func testSubmitAllGradesEveryStagedAnswer() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pdfURL = dir.appendingPathComponent("book.pdf")

        let deck = makeDeck(questionCount: 3)
        install(deck, pdfURL: pdfURL)

        let questions = deck.questionCards
        center.updateAnswer(cardID: questions[0].id) { $0.selectedIndex = 0 }
        center.stageAnswer(cardID: questions[1].id) { $0.text = "用低阶项近似函数" }

        XCTAssertEqual(center.stagedAnswerCount, 2, "两道题已作答、待提交")
        XCTAssertEqual(center.remainingQuestionCount, 3, "提交前都还算未提交")

        let submitted = center.submitAll()
        XCTAssertEqual(submitted, 2)
        XCTAssertEqual(center.answeredCount, 2, "一次性提交了所有已作答的题目")
        XCTAssertEqual(center.stagedAnswerCount, 0)
        XCTAssertEqual(center.remainingQuestionCount, 1, "空着的题目不会被伪造提交")
        XCTAssertFalse(center.canReport, "还有题未作答，不能生成报告")
    }

    func testSubmitAllIsNoOpWithoutStagedAnswers() {
        let deck = makeDeck(questionCount: 2)
        install(deck)
        XCTAssertEqual(center.stagedAnswerCount, 0)
        XCTAssertEqual(center.submitAll(), 0)
        XCTAssertEqual(center.answeredCount, 0)
    }

    func testSubmitAllEnablesReportOnlyWhenEverythingIsAnswered() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pdfURL = dir.appendingPathComponent("book.pdf")

        let deck = makeDeck(questionCount: 2)
        install(deck, pdfURL: pdfURL)
        for q in deck.questionCards {
            center.updateAnswer(cardID: q.id) { $0.text = "答案" }
        }
        XCTAssertEqual(center.submitAll(), 2)
        XCTAssertTrue(center.canReport, "全部作答后可生成诊断报告")
    }

    // MARK: 橡皮擦没有配置面板

    func testEraserHasNoConfigPanel() {
        XCTAssertFalse(ActiveTool.eraser.hasConfigPanel,
                       "橡皮擦不再有“全部收起”等入口")
        XCTAssertTrue(ActiveTool.draw.hasConfigPanel)
        XCTAssertTrue(ActiveTool.text.hasConfigPanel)
        XCTAssertFalse(ActiveTool.none.hasConfigPanel)
    }
}
