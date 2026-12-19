import Foundation

/// 语音提问期间鼠标停留出来的一块「用户正在看的东西」。
public struct AttentionCandidate: Identifiable, Equatable {
    public var id: String
    public var page: Int
    /// 归一化区域（左下原点，PDF 坐标），用于描述「范围」。
    public var region: ChunkRegion
    /// 「页面上部 / 页面中部 / 页面下部」。
    public var vertical: String
    /// 这块区域的 OCR 结果（可能为空：纯图无字）。
    public var ocrText: String?
    public var image: PlatformImage?
    /// 该页首次进入注意力视野的时间，用来算停留时长。
    public var firstSeenAt: Date
    /// 同一页被反复停留的次数（越多越说明注意力集中在这里）。
    public var captureCount: Int

    public init(id: String = UUID().uuidString, page: Int, region: ChunkRegion,
                vertical: String, ocrText: String? = nil, image: PlatformImage? = nil,
                firstSeenAt: Date = Date(), captureCount: Int = 1) {
        self.id = id; self.page = page; self.region = region; self.vertical = vertical
        self.ocrText = ocrText; self.image = image
        self.firstSeenAt = firstSeenAt; self.captureCount = captureCount
    }

    public static func == (lhs: AttentionCandidate, rhs: AttentionCandidate) -> Bool {
        lhs.id == rhs.id && lhs.captureCount == rhs.captureCount && lhs.ocrText == rhs.ocrText
    }
}

/// Agent 对一个候选区域给出的判断。
public struct AttentionDecision {
    public var candidate: AttentionCandidate
    public var accepted: Bool
    public var score: Double
    /// 判定依据（可解释，也写进引用里让模型知道为什么给这块）。
    public var reasons: [String]
    /// 结构化摘要：页面位置 + 范围 + 内容类型 + 置信度 + OCR 正文。
    public var structuredSummary: String
}

/// 「注意力 Agent」：把「鼠标停过的地方」判断成「用户真正在问的地方」。
///
/// 设计取舍：
/// - **纯本地判定**，零网络、零延迟。语音刚松开就要出结果，
///   走大模型判一次相关性的延迟（1–3s）会毁掉手感，而且它并不可靠。
/// - 判据是**可解释的加权信号**，每一条都能回述给用户/模型，
///   而不是黑箱打分。
/// - 只接受**高置信**的候选：宁可少加一个引用，也不要强行塞进无关截图
///   污染上下文（那会让模型答非所问）。
public enum AttentionAgent {

    /// 接受阈值：低于它的候选一律丢弃。
    public static let acceptThreshold = 0.45

    /// 指示词：出现这些词，说明用户的话指向「眼前这块内容」。
    static let pointerWords = ["这里", "这块", "这段", "这个", "这行", "这句", "该段",
                               "上面", "下面", "图中", "图里", "公式", "表达式",
                               "表格", "这一页", "当前页", "此处", "标出的"]

    static let formulaMarkers = ["=", "\\frac", "\\int", "\\sum", "^", "√", "∫", "∑", "≠", "≤", "≥"]
    static let figureMarkers = ["图", "表", "Figure", "Fig.", "Table", "曲线", "示意"]

    /// 对一批候选打分排序，只返回「接受了」的那些。
    public static func evaluate(question: String,
                                candidates: [AttentionCandidate],
                                currentPage: Int,
                                now: Date = Date()) -> [AttentionDecision] {
        guard !candidates.isEmpty else { return [] }
        let questionTokens = Set(HybridRetriever.tokenize(question))
        let hasPointerWord = pointerWords.contains { question.contains($0) }
        let questionIsVague = questionTokens.count < 4

        var decisions: [AttentionDecision] = []
        for candidate in candidates {
            var score = 0.0
            var reasons: [String] = []

            // ① 位置：在用户当前正在看的那一页。
            if candidate.page == currentPage {
                score += 0.32
                reasons.append("就在当前页")
            }

            // ② 指示词：用户的话指向眼前内容。
            if hasPointerWord {
                score += 0.22
                reasons.append("提问里有指示词")
            }

            // ③ 词汇重合：问的内容和这块 OCR 的文字对得上。
            let overlap = overlapRatio(questionTokens: questionTokens,
                                       text: candidate.ocrText ?? "")
            if overlap > 0 {
                score += min(0.30, overlap * 0.85)
                reasons.append(String(format: "内容词汇重合 %.0f%%", overlap * 100))
            }

            // ④ 停留时长：停得越久越说明在看这里。
            let dwell = now.timeIntervalSince(candidate.firstSeenAt)
            if dwell >= 1.2 {
                score += 0.16
                reasons.append("视线停留较久")
            } else if dwell >= 0.6 {
                score += 0.08
            }

            // ⑤ 反复停留：注意力反复回到同一块。
            if candidate.captureCount >= 2 {
                score += min(0.10, Double(candidate.captureCount - 1) * 0.04)
                reasons.append("反复停留")
            }

            // 极短的问题（「这一页讲什么」）在同时满足「当前页 + 指示词」时也算明确指向；
            // 反之，问句很空又没有任何内容重合，则压回阈值之下。
            if questionIsVague, !hasPointerWord, overlap == 0 {
                score *= 0.6
            }

            let accepted = score >= acceptThreshold
            decisions.append(AttentionDecision(
                candidate: candidate,
                accepted: accepted,
                score: min(1, score),
                reasons: reasons,
                structuredSummary: summary(for: candidate, score: min(1, score), reasons: reasons)))
        }

        return decisions
            .filter { $0.accepted }
            .sorted { $0.score > $1.score }
    }

    /// 问题 token 落在目标文本里的比例。
    static func overlapRatio(questionTokens: Set<String>, text: String) -> Double {
        guard !questionTokens.isEmpty, !text.isEmpty else { return 0 }
        let targetTokens = Set(HybridRetriever.tokenize(text))
        guard !targetTokens.isEmpty else { return 0 }
        let hit = questionTokens.intersection(targetTokens).count
        return Double(hit) / Double(questionTokens.count)
    }

    /// 这块区域里主要是什么（公式 / 图表 / 文字）。
    static func contentType(of text: String?) -> String {
        guard let text, !text.isEmpty else { return "图片区域" }
        if formulaMarkers.contains(where: { text.contains($0) }) { return "公式推导" }
        if figureMarkers.contains(where: { text.contains($0) }) { return "图表" }
        return "文字段落"
    }

    /// 结构化摘要：**隐含**在引用文字里的上下文。
    /// 模型读到的不是一段裸 OCR，而是「用户在哪一页、看的是哪一块、范围的边界、
    /// 这块是什么类型的内容、Agent 有多确定」。
    public static func summary(for candidate: AttentionCandidate,
                               score: Double,
                               reasons: [String]) -> String {
        let r = candidate.region
        let xRange = Int((r.x * 100).rounded())
        let xEnd = Int(((r.x + r.width) * 100).rounded())
        let yTop = Int(((1 - r.y - r.height) * 100).rounded())
        let yBottom = Int(((1 - r.y) * 100).rounded())
        let kind = contentType(of: candidate.ocrText)

        var lines: [String] = []
        lines.append("【用户注意力区域 · 第 \(candidate.page) 页 · \(candidate.vertical)】")
        lines.append("范围：横向 \(xRange)%–\(xEnd)%，纵向 \(yTop)%–\(yBottom)%（占页面 \(Int((r.width * 100).rounded()))%×\(Int((r.height * 100).rounded()))%）")
        lines.append("内容类型：\(kind)")
        lines.append("注意力置信度：\(String(format: "%.2f", score))" +
                     (reasons.isEmpty ? "" : "（\(reasons.joined(separator: " · "))）"))
        if let ocr = candidate.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty {
            lines.append("图中识别到的文字：")
            lines.append(ocr)
        } else {
            lines.append("（这块区域没有可识别文字，是一张图/表）")
        }
        lines.append("说明：以上是用户提问时正注视的内容，回答请优先结合它。")
        return lines.joined(separator: "\n")
    }
}
