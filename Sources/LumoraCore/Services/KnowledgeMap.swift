import Foundation

/// 一个被结构化出来的「概念」节点：名称 + 出处 + 定义摘录 + 相关公式 + 邻居。
public struct KnowledgeConcept: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var section: String
    public var pageNumber: Int
    public var definition: String?
    public var formulas: [String]
    /// 同章节 / 强共现的邻居概念 id（Agent 规划出的关联边）。
    public var relatedConceptIDs: [String]

    public init(id: String, name: String, section: String, pageNumber: Int,
                definition: String? = nil, formulas: [String] = [],
                relatedConceptIDs: [String] = []) {
        self.id = id; self.name = name; self.section = section
        self.pageNumber = pageNumber; self.definition = definition
        self.formulas = formulas; self.relatedConceptIDs = relatedConceptIDs
    }
}

/// 「Agent 规划」产出的结构化知识层：章节树 + 概念图 + 公式索引。
///
/// 它不替代原文检索，而是给检索**提供结构**：
/// · 命中某概念时，能顺着章节与邻居把上下文一起带出来；
/// · 让模型看到的是「这一节在讲什么」而不是一堆孤立片段。
public struct KnowledgeMap: Codable, Equatable {
    public var concepts: [KnowledgeConcept]
    /// 章节出现的先后顺序（结构化存储的顺序骨架）。
    public var sectionOrder: [String]
    /// 章节 → 概念 id。
    public var sectionConcepts: [String: [String]]
    public var generatedAt: String

    public init(concepts: [KnowledgeConcept] = [],
                sectionOrder: [String] = [],
                sectionConcepts: [String: [String]] = [:],
                generatedAt: String = "") {
        self.concepts = concepts
        self.sectionOrder = sectionOrder
        self.sectionConcepts = sectionConcepts
        self.generatedAt = generatedAt
    }

    public var isEmpty: Bool { concepts.isEmpty }

    public func concept(id: String) -> KnowledgeConcept? {
        concepts.first { $0.id == id }
    }

    /// 某章节下的概念（按页码排序）。
    public func concepts(inSection section: String) -> [KnowledgeConcept] {
        (sectionConcepts[section] ?? [])
            .compactMap { concept(id: $0) }
            .sorted { $0.pageNumber < $1.pageNumber }
    }

    /// 与某概念相关的邻居（含章节内其它概念）。
    public func neighbors(of id: String, limit: Int = 4) -> [KnowledgeConcept] {
        guard let node = concept(id: id) else { return [] }
        let direct = node.relatedConceptIDs.compactMap { concept(id: $0) }
        if direct.count >= limit { return Array(direct.prefix(limit)) }
        let sameSection = concepts(inSection: node.section)
            .filter { $0.id != id && !direct.contains($0) }
        return Array((direct + sameSection).prefix(limit))
    }
}

/// 从分块 + 目录**本地**构建知识图谱。
///
/// 刻意不依赖大模型：结构化这一步必须稳定、可重复、离线也能跑。
/// 模型只在「问答」时消费它，不参与生成结构，避免幻觉污染索引。
public enum KnowledgeMapBuilder {

    /// 定义句式：「X 是指 / 称为 / 定义为 / 叫做 …」
    static let definitionPatterns = [
        #"([\p{Han}A-Za-z0-9·（）()\-]{2,18})(?:是指|指的是|称为|被称为|定义为|叫做|即)\s*([^。；;\n]{6,120})"#,
        #"(?:定义|Definition)\s*[0-9.]*\s*[:：]?\s*([\p{Han}A-Za-z0-9·（）()\-]{2,18})\s*[：:]\s*([^。；;\n]{6,120})"#
    ]

    public static func build(from chunks: [PDFChunk],
                             outline: [OutlineItem] = [],
                             now: String = ISO8601DateFormatter().string(from: Date())) -> KnowledgeMap {
        var concepts: [KnowledgeConcept] = []
        var seen = Set<String>()
        var sectionOrder: [String] = []
        var sectionConcepts: [String: [String]] = [:]

        for chunk in chunks {
            // 未解析的视觉块没有可用文本。
            if chunk.isVisual, chunk.visionParsed != true { continue }
            let text = chunk.effectiveText
            guard !text.isEmpty else { continue }

            let section = chunk.section
            if sectionConcepts[section] == nil {
                sectionOrder.append(section)
                sectionConcepts[section] = []
            }

            // 1) 公式：优先 Vision 抽出的 LaTeX，其次文本里的 $$...$$
            var formulas: [String] = []
            if let latex = chunk.latex, !latex.isEmpty { formulas.append(latex) }
            formulas.append(contentsOf: extractFormulas(text))

            // 2) 定义句式 → 概念
            for pattern in definitionPatterns {
                guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
                let ns = text as NSString
                for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    guard match.numberOfRanges > 2 else { continue }
                    let name = ns.substring(with: match.range(at: 1))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let body = ns.substring(with: match.range(at: 2))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard name.count >= 2, body.count >= 6 else { continue }
                    let id = "c:" + normalized(name)
                    guard seen.insert(id).inserted else { continue }
                    concepts.append(KnowledgeConcept(id: id, name: name, section: section,
                                                     pageNumber: chunk.pageNumber,
                                                     definition: body,
                                                     formulas: Array(formulas.prefix(3))))
                    sectionConcepts[section, default: []].append(id)
                }
            }

            // 3) 只有公式没有定义句：也留一个公式节点，便于公式类提问定位。
            if formulas.isEmpty == false, concepts.last?.pageNumber != chunk.pageNumber {
                let name = "公式 · 第 \(chunk.pageNumber) 页"
                let id = "f:" + normalized(name)
                if seen.insert(id).inserted {
                    concepts.append(KnowledgeConcept(id: id, name: name, section: section,
                                                     pageNumber: chunk.pageNumber,
                                                     formulas: Array(formulas.prefix(3))))
                    sectionConcepts[section, default: []].append(id)
                }
            }
        }

        // 4) Agent 规划：同章节内按页码相邻 → 连边（限制每点度数，避免图爆炸）
        var bySection: [String: [KnowledgeConcept]] = [:]
        for c in concepts { bySection[c.section, default: []].append(c) }
        var related: [String: [String]] = [:]
        for (_, list) in bySection {
            let sorted = list.sorted { $0.pageNumber < $1.pageNumber }
            for (i, node) in sorted.enumerated() {
                var link: [String] = []
                if i > 0 { link.append(sorted[i - 1].id) }
                if i + 1 < sorted.count { link.append(sorted[i + 1].id) }
                related[node.id] = link
            }
        }
        concepts = concepts.map { node in
            var copy = node
            copy.relatedConceptIDs = related[node.id] ?? []
            return copy
        }

        // 目录顺序优先（章节树是结构化存储的骨架）
        let outlineOrder = flatten(outline).map(\.title)
        let ordered = outlineOrder.filter { sectionConcepts[$0] != nil } + sectionOrder
        var dedup: [String] = []
        var seenSection = Set<String>()
        for s in ordered where seenSection.insert(s).inserted { dedup.append(s) }

        return KnowledgeMap(concepts: concepts, sectionOrder: dedup,
                            sectionConcepts: sectionConcepts, generatedAt: now)
    }

    static func flatten(_ items: [OutlineItem]) -> [OutlineItem] {
        var out: [OutlineItem] = []
        for item in items {
            out.append(item)
            out.append(contentsOf: flatten(item.children))
        }
        return out
    }

    static func extractFormulas(_ text: String) -> [String] {
        var out: [String] = []
        let patterns = [#"\$\$(.+?)\$\$"#, #"\\\[(.+?)\\\]"#, #"\\\((.+?)\\\)"#]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern,
                                                    options: [.dotMatchesLineSeparators]) else { continue }
            let ns = text as NSString
            for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard match.numberOfRanges > 1 else { continue }
                let body = ns.substring(with: match.range(at: 1))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if body.count >= 3, !out.contains(body) { out.append(body) }
                if out.count >= 3 { return out }
            }
        }
        return out
    }

    static func normalized(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: " ", with: "")
    }
}

/// 检索时的「规划」层：先判断问题类型决定两类信号的侧重，
/// 再用知识图谱把命中的概念上下文补齐。
public enum KnowledgeAugmentedRetriever {

    public enum Intent: Equatable {
        case definition   // 「什么是 X」
        case formula      // 「这个公式/怎么推」
        case passage      // 找原文某段话
        case general
    }

    public static func intent(of query: String) -> Intent {
        let q = query
        if ["什么是", "是指", "定义", "含义", "概念"].contains(where: { q.contains($0) }) {
            return .definition
        }
        if ["公式", "推导", "证明", "等于", "计算", "求解", "求导", "积分"].contains(where: { q.contains($0) }) {
            return .formula
        }
        if ["原文", "哪一页", "出自", "提到", "在哪", "查找"].contains(where: { q.contains($0) }) {
            return .passage
        }
        return .general
    }

    /// 混合检索 + 知识图谱扩展。
    public static func search(_ query: String,
                              chunks: [PDFChunk],
                              map: KnowledgeMap?,
                              limit: Int = 5) -> [PDFChunk] {
        var hits = HybridRetriever.search(query, in: chunks, limit: max(limit, 4))
        guard let map, !map.isEmpty, hits.count < limit + 2 else { return hits }

        // 命中的章节 → 该章节的概念所对应的页 → 补相邻 chunk（最多补 2 条）。
        let sections = Set(hits.map(\.section))
        var extraPages: [Int] = []
        for section in sections {
            for concept in map.concepts(inSection: section) {
                if !extraPages.contains(concept.pageNumber) { extraPages.append(concept.pageNumber) }
            }
        }
        for page in extraPages where hits.count < limit {
            guard !hits.contains(where: { $0.pageNumber == page }) else { continue }
            if let chunk = chunks.first(where: { $0.pageNumber == page && !$0.effectiveText.isEmpty }) {
                hits.append(chunk)
            }
        }
        return hits
    }
}
