import XCTest
@testable import LumoraCore

/// 本轮修复 / 新功能的回归测试：
/// · Esc 关掉笔迹气泡但**保留笔迹**并退出工具
/// · 语音提问的「注意力 Agent」判定（松手后才决定要不要加引用）
@MainActor
final class EscBubbleAndAttentionTests: XCTestCase {

    // MARK: Esc 关气泡

    /// 造一条 ink 笔迹并让它处于「气泡已弹出」状态。
    private func makeStateWithInk() -> (ReaderState, Annotation) {
        let state = ReaderState.shared
        state.annotations.removeAll()
        state.activeTool = .draw
        let ann = Annotation(pageNumber: 1, kind: .ink, strokes: [],
                             anchor: .init(x: 0.4, y: 0.6), createdAt: "2026-01-01T00:00:00Z")
        state.annotations.append(ann)
        state.selectedAnnotationID = ann.id
        return (state, ann)
    }

    func testEscClosesBubbleButKeepsStroke() {
        let (state, ann) = makeStateWithInk()
        defer { state.annotations.removeAll(); state.selectedAnnotationID = nil }

        XCTAssertTrue(state.dismissAnnotationBubble(), "有笔迹气泡时 Esc 应当被消费")

        XCTAssertNil(state.selectedAnnotationID, "气泡必须收起")
        XCTAssertTrue(state.annotations.contains { $0.id == ann.id },
                      "笔迹必须保留 —— Esc 不是删除，这是和红色 ✕ 的关键区别")
        XCTAssertEqual(state.activeTool, .none, "同时要退出笔迹工具")
    }

    func testEscDoesNothingWhenNoInkBubble() {
        let state = ReaderState.shared
        state.annotations.removeAll()
        state.selectedAnnotationID = nil

        XCTAssertFalse(state.dismissAnnotationBubble(), "没有气泡时不该消费 Esc，应继续往下分层处理")
    }

    func testEscIgnoresNonInkAnnotations() {
        let state = ReaderState.shared
        state.annotations.removeAll()
        // 文字标注不该被「笔迹气泡」拦截。
        let text = Annotation(pageNumber: 1, kind: .text, strokes: [],
                              text: "注", anchor: .init(x: 0.2, y: 0.2),
                              createdAt: "2026-01-01T00:00:00Z")
        state.annotations.append(text)
        state.selectedAnnotationID = text.id
        defer { state.annotations.removeAll(); state.selectedAnnotationID = nil }

        XCTAssertFalse(state.dismissAnnotationBubble())
        XCTAssertEqual(state.selectedAnnotationID, text.id, "非笔迹标注的选择不该被清掉")
    }

    // MARK: 注意力 Agent

    private func candidate(page: Int = 3,
                           ocr: String? = "传递函数定义为输出拉普拉斯变换与输入拉普拉斯变换之比",
                           vertical: String = "页面中部",
                           firstSeen: Date = Date().addingTimeInterval(-2),
                           count: Int = 1) -> AttentionCandidate {
        AttentionCandidate(page: page,
                           region: ChunkRegion(x: 0.07, y: 0.29, width: 0.86, height: 0.42),
                           vertical: vertical, ocrText: ocr,
                           firstSeenAt: firstSeen, captureCount: count)
    }

    func testAcceptsRegionThatMatchesQuestionAndPage() {
        let decisions = AttentionAgent.evaluate(
            question: "这段传递函数怎么推出来的",
            candidates: [candidate()],
            currentPage: 3)

        XCTAssertEqual(decisions.count, 1, "同页 + 指示词 + 内容重合 → 应当采纳")
        XCTAssertGreaterThanOrEqual(decisions[0].score, AttentionAgent.acceptThreshold)
    }

    func testRejectsRegionOnAnotherPageWithNoOverlap() {
        let decisions = AttentionAgent.evaluate(
            question: "今天天气怎么样",
            candidates: [candidate(page: 9)],
            currentPage: 3)

        XCTAssertTrue(decisions.isEmpty, "不同页且内容毫无重合 → 不该强行塞引用")
    }

    func testPointerWordAloneIsNotEnoughOnOtherPage() {
        // 「这段」是强指示词，但区域压根不在当前页、内容也不搭 → 仍应拒绝。
        let decisions = AttentionAgent.evaluate(
            question: "这段是什么意思",
            candidates: [candidate(page: 12)],
            currentPage: 3)
        XCTAssertTrue(decisions.isEmpty, "指示词不足以越过位置与内容的硬条件")
    }

    func testLongerDwellRaisesScore() {
        let short = AttentionAgent.evaluate(
            question: "看看这里",
            candidates: [candidate(firstSeen: Date().addingTimeInterval(-0.1))],
            currentPage: 3)
        let long = AttentionAgent.evaluate(
            question: "看看这里",
            candidates: [candidate(firstSeen: Date().addingTimeInterval(-2.5))],
            currentPage: 3)

        let shortScore = short.first?.score ?? 0
        let longScore = long.first?.score ?? 0
        XCTAssertGreaterThan(longScore, shortScore, "停留更久 → 注意力更确定 → 分数更高")
    }

    func testStructuredSummaryCarriesPositionRangeKindAndConfidence() {
        let summary = AttentionAgent.summary(for: candidate(), score: 0.72,
                                             reasons: ["就在当前页", "提问里有指示词"])
        XCTAssertTrue(summary.contains("第 3 页"))
        XCTAssertTrue(summary.contains("页面中部"))
        XCTAssertTrue(summary.contains("范围："), "要带范围，模型才知道看的是哪一块")
        XCTAssertTrue(summary.contains("内容类型："))
        XCTAssertTrue(summary.contains("0.72"), "置信度要写进去")
        XCTAssertTrue(summary.contains("传递函数"), "OCR 正文要带上")
    }

    func testContentTypeDetection() {
        XCTAssertEqual(AttentionAgent.contentType(of: "G(s) = \\frac{1}{s+1}"), "公式推导")
        XCTAssertEqual(AttentionAgent.contentType(of: "图 3-2 系统框图"), "图表")
        XCTAssertEqual(AttentionAgent.contentType(of: "这是一段普通说明文字"), "文字段落")
        XCTAssertEqual(AttentionAgent.contentType(of: nil), "图片区域")
    }

    func testBestCandidateRanksFirstWhenSeveralAccepted() {
        let weak = candidate(page: 3, ocr: "无关内容", firstSeen: Date().addingTimeInterval(-0.1))
        let strong = candidate(page: 3, ocr: "传递函数定义为输出与输入之比，可推导稳定性判据",
                               firstSeen: Date().addingTimeInterval(-3), count: 3)
        let decisions = AttentionAgent.evaluate(
            question: "这段传递函数怎么推导稳定性",
            candidates: [weak, strong],
            currentPage: 3)

        XCTAssertFalse(decisions.isEmpty)
        XCTAssertEqual(decisions[0].candidate.id, strong.id, "更贴合的那个必须排在前面")
    }
}
