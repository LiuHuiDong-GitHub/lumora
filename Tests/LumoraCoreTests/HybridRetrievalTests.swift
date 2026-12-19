import XCTest
@testable import LumoraCore

/// 混合检索（BM25 + 向量 + RRF）与结构化知识层的回归测试。
final class HybridRetrieverTests: XCTestCase {

    private func chunk(_ text: String, page: Int, section: String = "第一章") -> PDFChunk {
        PDFChunk(pageNumber: page, section: section, kind: .text, text: text,
                 createdAt: "2026-01-01T00:00:00Z")
    }

    private var corpus: [PDFChunk] {
        [
            chunk("反馈控制系统的核心是负反馈回路，通过误差信号调节输出。", page: 10),
            chunk("传递函数定义为线性系统输出拉普拉斯变换与输入拉普拉斯变换之比。", page: 12),
            chunk("稳定性判据：闭环极点在复平面左半平面时系统稳定。", page: 18),
            chunk("桑德斯 diagram 用于频域分析，伯德图展示幅频与相频特性。", page: 24),
            chunk("整本书的排版与前言说明，与专业内容无关。", page: 1, section: "前言")
        ]
    }

    // MARK: 分词

    func testTokenizerSplitsCJKIntoBigramsAndKeepsLatinWords() {
        let tokens = HybridRetriever.tokenize("负反馈 feedback loop")
        XCTAssertTrue(tokens.contains("反馈"), "中文必须切出 2-gram")
        XCTAssertTrue(tokens.contains("负反"))
        XCTAssertTrue(tokens.contains("feedback"), "英文按词保留")
    }

    // MARK: BM25

    func testBM25FindsExactTerm() {
        let ranking = HybridRetriever.bm25Ranking(
            queryTokens: HybridRetriever.tokenize("传递函数"),
            docs: corpus.enumerated().map { (index: $0.offset, chunk: $0.element) })
        XCTAssertEqual(ranking.first, 1, "「传递函数」应命中原样包含它的那一段")
    }

    func testBM25IgnoresUnrelatedText() {
        let ranking = HybridRetriever.bm25Ranking(
            queryTokens: HybridRetriever.tokenize("拉普拉斯"),
            docs: corpus.enumerated().map { (index: $0.offset, chunk: $0.element) })
        XCTAssertFalse(ranking.contains(4), "前言不该被专业词命中")
    }

    // MARK: 向量

    func testVectorRecallBeatsPureKeywordOrder() {
        // 「负反馈回路」与「反馈回路」不是完全相同的串，BM25 也能命中，
        // 但向量余弦应当同样给出非零相似度（保证改写表述能被召回）。
        let q = HybridRetriever.vector(for: HybridRetriever.tokenize("反馈回路"))
        let d = HybridRetriever.vector(for: HybridRetriever.tokenize("负反馈回路在系统中的调节"))
        XCTAssertGreaterThan(HybridRetriever.cosine(q, d), 0.05,
                             "相近表述必须有正向相似度")
    }

    func testVectorRankingReturnsNothingForGarbage() {
        let ranking = HybridRetriever.vectorRanking(
            queryTokens: HybridRetriever.tokenize("zzz qqq"),
            docs: corpus.enumerated().map { (index: $0.offset, chunk: $0.element) })
        XCTAssertTrue(ranking.isEmpty, "完全无关的词不该硬凑结果")
    }

    // MARK: RRF 融合

    func testRRFPrefersItemsRankedHighByBothSignals() {
        // 1 号在两路都排第一 → 融合后仍应第一；仅一路靠前的不该反超。
        let fused = HybridRetriever.rrf([[1, 2, 3], [1, 3, 2]])
        XCTAssertEqual(fused.first?.index, 1)
    }

    func testSearchReturnsRelevantChunkFirst() {
        let hits = HybridRetriever.search("什么决定系统稳定性", in: corpus, limit: 3)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.prefix(2).contains { $0.pageNumber == 18 },
                      "问稳定性应优先召回稳定性判据那段")
    }

    func testUnparsedVisualChunksAreSkipped() {
        var visual = chunk("图 1-1", page: 30)
        visual.kind = .image
        visual.visionParsed = false
        let hits = HybridRetriever.search("图", in: corpus + [visual], limit: 5)
        XCTAssertFalse(hits.contains { $0.pageNumber == 30 },
                       "没有 Vision 解析结果的图不该参与检索")
    }
}

/// 结构化知识层（概念 / 公式 / 章节树）的测试。
final class KnowledgeMapTests: XCTestCase {

    private var chunks: [PDFChunk] {
        [
            PDFChunk(pageNumber: 10, section: "第一章 绪论", kind: .text,
                     text: "反馈是指把系统输出量的一部分回送到输入端进行比较的过程。",
                     createdAt: "2026-01-01T00:00:00Z"),
            PDFChunk(pageNumber: 11, section: "第一章 绪论", kind: .text,
                     text: "传递函数定义为输出与输入拉普拉斯变换之比，记作 \\(G(s)\\)。",
                     createdAt: "2026-01-01T00:00:00Z"),
            PDFChunk(pageNumber: 20, section: "第二章 稳定性", kind: .text,
                     text: "临界稳定是指系统输出等幅振荡的情形。",
                     createdAt: "2026-01-01T00:00:00Z")
        ]
    }

    func testBuildsConceptsFromDefinitionSentences() {
        let map = KnowledgeMapBuilder.build(from: chunks)
        let names = map.concepts.map(\.name)
        XCTAssertTrue(names.contains { $0.contains("反馈") })
        XCTAssertTrue(names.contains { $0.contains("传递函数") }, "定义句要能抽出概念")
    }

    func testGroupsConceptsBySectionAndKeepsOrder() {
        let map = KnowledgeMapBuilder.build(from: chunks)
        XCTAssertEqual(map.sectionOrder.first, "第一章 绪论")
        XCTAssertFalse(map.concepts(inSection: "第一章 绪论").isEmpty)
        XCTAssertEqual(map.concepts(inSection: "第二章 稳定性").first?.pageNumber, 20)
    }

    func testConceptsGetNeighborsWithinSection() {
        let map = KnowledgeMapBuilder.build(from: chunks)
        guard let first = map.concepts(inSection: "第一章 绪论").first else {
            return XCTFail("第一章应有概念")
        }
        XCTAssertFalse(map.neighbors(of: first.id).isEmpty, "同章节概念应被规划成邻居")
    }

    func testExtractsFormulaNodes() {
        let map = KnowledgeMapBuilder.build(from: chunks)
        XCTAssertTrue(map.concepts.contains { !$0.formulas.isEmpty },
                      "带公式的段落要留下公式索引")
    }

    func testEmptyChunksProduceEmptyMap() {
        let map = KnowledgeMapBuilder.build(from: [])
        XCTAssertTrue(map.isEmpty)
    }

    // MARK: 检索规划

    func testIntentClassification() {
        XCTAssertEqual(KnowledgeAugmentedRetriever.intent(of: "什么是传递函数"), .definition)
        XCTAssertEqual(KnowledgeAugmentedRetriever.intent(of: "这个公式怎么推导"), .formula)
        XCTAssertEqual(KnowledgeAugmentedRetriever.intent(of: "这段话出自哪一页"), .passage)
        XCTAssertEqual(KnowledgeAugmentedRetriever.intent(of: "控制系统怎么调"), .general)
    }

    func testKnowledgeAugmentationAddsSectionContext() {
        let map = KnowledgeMapBuilder.build(from: chunks)
        let hits = KnowledgeAugmentedRetriever.search("什么是反馈", chunks: chunks,
                                                      map: map, limit: 3)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.contains { $0.pageNumber == 10 } || hits.contains { $0.pageNumber == 11 },
                      "命中章节后应把该章节的概念页一起带出")
    }
}

/// 导出 / 分享链接的测试。
final class AiExportServiceTests: XCTestCase {

    private var message: AIMessage {
        AIMessage(role: .assistant,
                  content: "## 结论\n\n**负反馈**让系统收敛。\n\n- 要点一\n- 要点二\n\n```swift\nlet x = 1 < 2\n```",
                  timestamp: "2026-01-01T00:00:00Z", model: "gpt-5.6-sol",
                  quoteLabel: "选中文本 · 第 3 页")
    }

    func testMarkdownContainsQuestionAndAnswer() {
        let md = AiExportService.markdown(question: "什么是负反馈", message: message,
                                          bookTitle: "工程控制论")
        XCTAssertTrue(md.contains("# 工程控制论"))
        XCTAssertTrue(md.contains("## 提问"))
        XCTAssertTrue(md.contains("什么是负反馈"))
        XCTAssertTrue(md.contains("负反馈"))
        XCTAssertTrue(md.contains("gpt-5.6-sol"))
    }

    func testHTMLConversionEscapesAndKeepsStructure() {
        let html = AiExportService.html(fromMarkdown: message.content)
        XCTAssertTrue(html.contains("<h2>结论</h2>"))
        XCTAssertTrue(html.contains("<strong>负反馈</strong>"))
        XCTAssertTrue(html.contains("<li>要点一</li>"))
        // 代码块里的 `<` 必须转义，否则分享页会被标签吃掉。
        XCTAssertTrue(html.contains("1 &lt; 2"))
    }

    func testRenderedSharePageIsSelfContained() throws {
        let html = AiExportService.renderHTML(question: "什么是负反馈",
                                              message: message,
                                              bookTitle: "工程控制论")
        XCTAssertTrue(html.contains("<style>"), "分享页必须自带样式（单文件可分享）")
        XCTAssertTrue(html.contains("什么是负反馈"))
        XCTAssertTrue(html.contains("选中文本 · 第 3 页"))
    }

    func testShareFileIsWrittenToDisk() throws {
        let url = try AiExportService.shareHTML(question: "什么是负反馈 / 用途:测试",
                                                message: message,
                                                bookTitle: "工程控制论")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(url.pathExtension, "html")
        XCTAssertFalse(url.lastPathComponent.contains("/"), "文件名不能带路径分隔符")
    }

    func testSafeFileStemHandlesEmptyInput() {
        XCTAssertEqual(AiExportService.safeFileStem("   "), "answer")
        XCTAssertEqual(AiExportService.safeFileStem("a/b:c"), "a_b_c")
    }
}

/// 思考模式与首 token 竞速的基础行为。
final class ReasoningModeTests: XCTestCase {

    func testReasoningCyclesThroughThreeModes() {
        XCTAssertEqual(AIService.ReasoningMode.auto.next, .alwaysOn)
        XCTAssertEqual(AIService.ReasoningMode.alwaysOn.next, .alwaysOff)
        XCTAssertEqual(AIService.ReasoningMode.alwaysOff.next, .auto)
    }

    func testHeavyQuestionGetsMoreThinkingInAutoMode() {
        let service = AIService.shared
        XCTAssertEqual(service.reasoningEffort(for: "什么是反馈", mode: .auto), "low",
                       "简单定义类问题用 low：和 minimal 一样快但不会被网关吞掉回答")
        XCTAssertEqual(service.reasoningEffort(for: "请证明稳定性判据并推导传递函数", mode: .auto),
                       "medium", "需要推导的问题才多花时间想")
        XCTAssertEqual(service.reasoningEffort(for: "什么是反馈", mode: .alwaysOn), "high")
        XCTAssertNil(service.reasoningEffort(for: "请证明定理", mode: .alwaysOff),
                     "「直接回答」= 不带思考参数（实测 minimal 会返回空回答）")
    }

    func testHedgeGateLetsExactlyOneWinnerThrough() {
        let gate = HedgeGate()
        XCTAssertTrue(gate.tryClaim(0), "第一次声明应胜出")
        XCTAssertFalse(gate.tryClaim(1), "后到的一路必须被拦下")
        XCTAssertTrue(gate.tryClaim(0), "胜出者可以继续写")
        XCTAssertTrue(gate.decided)
    }
}
