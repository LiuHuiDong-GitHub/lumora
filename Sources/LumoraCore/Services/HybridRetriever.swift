import Foundation

/// 全书检索：**BM25（关键词精确匹配）× 向量（语义近似）**，用 RRF 融合。
///
/// 为什么不是二选一：
/// · BM25 对「术语、公式名、变量名、页码引用」这类精确信号极强，但换一种说法就召不回；
/// · 向量对「同义改写、相近表述」更强，但对生僻专有名词容易漂。
/// 混合起来再按名次融合（Reciprocal Rank Fusion），两类信号互不吞并，
/// 这是工业界 RAG 的默认解法。
///
/// 向量部分用**本地哈希向量**（hashing trick）：把字符 n-gram 通过哈希映射到
/// 固定维度并做符号散列，再 L2 归一化。好处是零依赖、离线可用、毫秒级；
/// 语义能力弱于神经 embedding，但足以把「相同概念的不同表述」拉到一起。
/// 若将来接入 embedding 服务，只需替换 `vector(for:)`，其余流程不变。
public enum HybridRetriever {

    /// BM25 参数（经典取值）。
    static let k1: Double = 1.2
    static let b: Double = 0.75
    /// RRF 平滑常数。
    static let rrfK: Double = 60
    /// 哈希向量维度。
    static let dim = 512

    // MARK: 对外

    /// 混合检索入口：返回按融合分排序的 chunk。
    public static func search(_ query: String,
                              in chunks: [PDFChunk],
                              limit: Int = 6) -> [PDFChunk] {
        guard !chunks.isEmpty else { return [] }
        let queryTokens = tokenize(query)
        guard !queryTokens.isEmpty else { return [] }

        // 参与检索的候选：视觉块未解析时没有可用文本，先排除。
        let candidates = chunks.enumerated().filter { _, chunk in
            !(chunk.isVisual && chunk.visionParsed != true)
        }
        guard !candidates.isEmpty else { return [] }

        let docs = candidates.map { (index: $0.offset, chunk: $0.element) }

        let bm25 = bm25Ranking(queryTokens: queryTokens, docs: docs)
        let vec = vectorRanking(queryTokens: queryTokens, docs: docs)

        let fused = rrf([bm25, vec])
        let byIndex = Dictionary(uniqueKeysWithValues: candidates.map { ($0.offset, $0.element) })

        return fused
            .prefix(limit)
            .compactMap { byIndex[$0.index] }
    }

    // MARK: 分词（中英混合）

    /// 英文/数字按词切分，中文按 **2-gram + 单字** 切分（无需分词器）。
    public static func tokenize(_ text: String) -> [String] {
        let lowered = text.lowercased()
        var tokens: [String] = []
        var latinBuffer = ""

        func flushLatin() {
            if latinBuffer.count >= 2 { tokens.append(latinBuffer) }
            latinBuffer = ""
        }

        for ch in lowered {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                latinBuffer.append(ch)
            } else if isCJK(ch) {
                flushLatin()
                tokens.append(String(ch))
            } else {
                flushLatin()
            }
        }
        flushLatin()

        // 中文 2-gram（在原始字符串上按连续 CJK 段生成）
        var run: [Character] = []
        func flushRun() {
            if run.count >= 2 {
                for i in 0..<(run.count - 1) {
                    tokens.append(String(run[i...i + 1]))
                }
            }
            run = []
        }
        for ch in lowered {
            if isCJK(ch) { run.append(ch) } else { flushRun() }
        }
        flushRun()

        return tokens.filter { $0.count >= 1 }
    }

    static func isCJK(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(scalar.value)
            || (0x3400...0x4DBF).contains(scalar.value)
    }

    // MARK: BM25

    /// 返回 (chunk 在入参数组里的位置, 分数)，按分数降序。
    static func bm25Ranking(queryTokens: [String],
                            docs: [(index: Int, chunk: PDFChunk)]) -> [Int] {
        guard !docs.isEmpty else { return [] }
        let docTokens: [[String]] = docs.map { tokenize($0.chunk.effectiveText) }
        let docLengths = docTokens.map { Double($0.count) }
        let avgLength = max(1, docLengths.reduce(0, +) / Double(docLengths.count))
        let totalDocs = Double(docs.count)

        // 文档频率
        var df: [String: Int] = [:]
        for tokens in docTokens {
            for t in Set(tokens) { df[t, default: 0] += 1 }
        }

        var scored: [(index: Int, score: Double)] = []
        for (i, tokens) in docTokens.enumerated() {
            var tf: [String: Int] = [:]
            for t in tokens { tf[t, default: 0] += 1 }

            var score = 0.0
            for q in Set(queryTokens) {
                guard let f = tf[q], f > 0 else { continue }
                let n = Double(df[q] ?? 0)
                // BM25 的 IDF（加 1 防止负数）
                let idf = log(1 + (totalDocs - n + 0.5) / (n + 0.5))
                let denom = Double(f) + k1 * (1 - b + b * docLengths[i] / avgLength)
                score += idf * (Double(f) * (k1 + 1)) / max(denom, 0.0001)
            }
            if score > 0 { scored.append((docs[i].index, score)) }
        }
        return scored.sorted { $0.score > $1.score }.map(\.index)
    }

    // MARK: 向量（本地哈希向量 + 余弦）

    /// 返回 (chunk 在入参数组里的位置)，按余弦相似度降序。
    static func vectorRanking(queryTokens: [String],
                              docs: [(index: Int, chunk: PDFChunk)]) -> [Int] {
        let queryVector = vector(for: queryTokens)
        var scored: [(index: Int, score: Double)] = []
        for doc in docs {
            let docVector = vector(for: tokenize(doc.chunk.effectiveText))
            let score = cosine(queryVector, docVector)
            if score > 0.02 { scored.append((doc.index, score)) }
        }
        return scored.sorted { $0.score > $1.score }.map(\.index)
    }

    /// hashing trick：token → 固定维度 + 符号散列，L2 归一化。
    static func vector(for tokens: [String]) -> [Double] {
        var v = [Double](repeating: 0, count: dim)
        for token in tokens {
            let h = fnv1a(token)
            let idx = Int(h % UInt64(dim))
            let sign: Double = ((h >> 40) & 1) == 0 ? 1 : -1
            v[idx] += sign
        }
        var norm = 0.0
        for x in v { norm += x * x }
        norm = sqrt(norm)
        if norm > 0 { for i in v.indices { v[i] /= norm } }
        return v
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count else { return 0 }
        var dot = 0.0
        for i in a.indices { dot += a[i] * b[i] }
        return dot
    }

    static func fnv1a(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }

    // MARK: RRF 融合

    /// Reciprocal Rank Fusion：score = Σ 1/(k + rank)。
    /// 只看名次不看绝对分数，因此 BM25 与余弦的量纲差异不会互相压制。
    static func rrf(_ rankings: [[Int]]) -> [(index: Int, score: Double)] {
        var scores: [Int: Double] = [:]
        for ranking in rankings {
            for (rank, index) in ranking.enumerated() {
                scores[index, default: 0] += 1.0 / (rrfK + Double(rank + 1))
            }
        }
        return scores
            .map { (index: $0.key, score: $0.value) }
            .sorted { $0.score > $1.score }
    }
}
