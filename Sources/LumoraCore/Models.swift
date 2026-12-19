import Foundation

// MARK: - Platform-agnostic domain models (reused by macOS & iPad)

public struct PDFDocumentInfo: Identifiable, Equatable, Codable {
    public var id = UUID()
    public var fileName: String
    public var fileURL: String?
    public var pageCount: Int
    public var isScanned: Bool
    public var fileSize: Int64
    public init(fileName: String, fileURL: String?, pageCount: Int,
                isScanned: Bool, fileSize: Int64) {
        self.fileName = fileName; self.fileURL = fileURL
        self.pageCount = pageCount; self.isScanned = isScanned; self.fileSize = fileSize
    }
}

public struct OutlineItem: Identifiable, Equatable, Codable {
    public var id: String
    public var title: String
    public var level: Int
    public var pageNumber: Int
    public var hasBookmark: Bool
    public var hasNote: Bool
    public var isExpanded: Bool
    public var children: [OutlineItem]
    /// When set, this is a synthetic "AI 导学" entry that jumps to a virtual
    /// page (0-based index into the injected study pages).
    public var virtualPage: Int?
    public init(id: String, title: String, level: Int, pageNumber: Int,
                hasBookmark: Bool, hasNote: Bool,
                isExpanded: Bool = true, children: [OutlineItem] = [],
                virtualPage: Int? = nil) {
        self.id = id; self.title = title; self.level = level; self.pageNumber = pageNumber
        self.hasBookmark = hasBookmark; self.hasNote = hasNote
        self.isExpanded = isExpanded; self.children = children
        self.virtualPage = virtualPage
    }
    public func flattened() -> [OutlineItem] {
        var result: [OutlineItem] = [self]
        if isExpanded { for c in children { result.append(contentsOf: c.flattened()) } }
        return result
    }
}

public enum BackgroundTheme: String, CaseIterable, Identifiable, Codable {
    case glass, white, chrome
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .glass:  return "毛玻璃"
        case .white:  return "白色"
        case .chrome: return "暗灰"
        }
    }
}

public enum ActiveTool: String, CaseIterable, Identifiable, Codable {
    case none, draw, text, eraser
    public var id: String { rawValue }
    public var symbolName: String {
        switch self {
        case .draw: return "scribble"; case .text: return "textformat.alt"
        case .eraser: return "eraser.fill"; case .none: return "pencil"
        }
    }
    public var label: String {
        switch self {
        case .draw: return "手写标注"; case .text: return "添加文字"
        case .eraser: return "橡皮擦"; case .none: return "工具菜单"
        }
    }
    /// Whether right-clicking the tool opens a configuration popover. The eraser
    /// has no options (its old “全部收起” entry was removed), so it never shows one.
    public var hasConfigPanel: Bool {
        switch self {
        case .draw, .text: return true
        case .eraser, .none: return false
        }
    }
}

public enum AnnotationKind: String, Codable {
    case ink
    case text
    /// 选中文字后的「浅色透明涂鸦」——通常由选文快捷条（write notes）创建，
    /// 用来把笔记挂到一段真实文本上。
    case highlight
}

/// 页面归一化矩形（0…1），用于选中文字的高亮区域，跨缩放/滚动稳定。
public struct NormalizedRect: Codable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public struct Annotation: Codable, Identifiable, Equatable {
    public var id: String
    public var pageNumber: Int
    public var kind: AnnotationKind
    public var strokes: [Stroke]
    public var text: String?
    public var anchor: Point
    public var createdAt: String
    /// Per-text-annotation styling (optional for backward compatibility with
    /// older `.lumora` files that predate the text tool).
    public var textColorHex: String?
    public var textSize: Double?
    /// Highlight geometry (only for `.highlight`), page-normalized per text line.
    public var highlightRects: [NormalizedRect]?
    public init(id: String = UUID().uuidString, pageNumber: Int, kind: AnnotationKind,
                strokes: [Stroke], text: String? = nil, anchor: Point, createdAt: String,
                textColorHex: String? = nil, textSize: Double? = nil,
                highlightRects: [NormalizedRect]? = nil) {
        self.id = id; self.pageNumber = pageNumber; self.kind = kind
        self.strokes = strokes; self.text = text; self.anchor = anchor
        self.createdAt = createdAt
        self.textColorHex = textColorHex; self.textSize = textSize
        self.highlightRects = highlightRects
    }
}

public enum NoteSource: String, Codable { case keyboard, applePencil, photoUpload }

public struct Note: Codable, Identifiable, Equatable {
    public var id: String
    public var pageNumber: Int
    public var annotationId: String?
    public var content: String
    public var source: NoteSource
    public var imageDataBase64: String?
    /// Ordered image attachments. `imageDataBase64` is retained for old files.
    public var imageDataBase64s: [String]
    /// Normalized handwriting strokes for the note canvas.
    public var handwritingStrokes: [Stroke]
    /// 手稿底图：从 iPhone / iPad 通过连续互通「添加速绘」送来的图像，
    /// 铺在手稿画布最下面，笔迹画在它之上。
    public var handwritingBackdropBase64: String?
    public var createdAt: String
    public var updatedAt: String

    private enum CodingKeys: String, CodingKey {
        case id, pageNumber, annotationId, content, source, imageDataBase64
        case imageDataBase64s, handwritingStrokes, handwritingBackdropBase64
        case createdAt, updatedAt
    }

    public init(id: String = UUID().uuidString, pageNumber: Int, annotationId: String?,
                content: String, source: NoteSource, imageDataBase64: String? = nil,
                imageDataBase64s: [String] = [], handwritingStrokes: [Stroke] = [],
                handwritingBackdropBase64: String? = nil,
                createdAt: String, updatedAt: String) {
        self.id = id; self.pageNumber = pageNumber; self.annotationId = annotationId
        self.content = content; self.source = source; self.imageDataBase64 = imageDataBase64
        self.imageDataBase64s = imageDataBase64s
        self.handwritingStrokes = handwritingStrokes
        self.handwritingBackdropBase64 = handwritingBackdropBase64
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        pageNumber = try c.decode(Int.self, forKey: .pageNumber)
        annotationId = try c.decodeIfPresent(String.self, forKey: .annotationId)
        content = try c.decode(String.self, forKey: .content)
        source = try c.decode(NoteSource.self, forKey: .source)
        imageDataBase64 = try c.decodeIfPresent(String.self, forKey: .imageDataBase64)
        imageDataBase64s = try c.decodeIfPresent([String].self, forKey: .imageDataBase64s)
            ?? imageDataBase64.map { [$0] } ?? []
        handwritingStrokes = try c.decodeIfPresent([Stroke].self, forKey: .handwritingStrokes) ?? []
        handwritingBackdropBase64 = try c.decodeIfPresent(String.self, forKey: .handwritingBackdropBase64)
        createdAt = try c.decode(String.self, forKey: .createdAt)
        updatedAt = try c.decode(String.self, forKey: .updatedAt)
    }
}

public struct Bookmark: Codable, Identifiable, Equatable {
    public var id: String
    public var pageNumber: Int
    public var title: String
    public var createdAt: String
    /// 页面内纵向位置（0…1，从页顶算）。nil = 整页书签（旧数据）。
    public var anchorY: Double?

    public init(id: String = UUID().uuidString, pageNumber: Int, title: String,
                createdAt: String, anchorY: Double? = nil) {
        self.id = id; self.pageNumber = pageNumber; self.title = title
        self.createdAt = createdAt; self.anchorY = anchorY
    }

    /// 目录里显示的书签前几个字。
    public var shortTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(t.prefix(5))
    }
}

public enum MessageRole: String, Codable { case user, assistant }

public struct AIMessage: Codable, Identifiable, Equatable {
    public var id: String
    public var role: MessageRole
    public var content: String
    public var timestamp: String
    public var model: String?
    public var contextType: String?
    public var contextId: String?
    /// Quoted content attached to a user message (e.g. the ink/page text the
    /// user referenced with “Ask GPT”), shown in the panel and sent to the LLM.
    public var quoteText: String?
    /// Short label for the quoted content (e.g. “手写笔迹截选 · 第 3 页”).
    public var quoteLabel: String?
    /// Structured references for each quoted item, so the panel can render
    /// compact, clickable chips that jump back to the source page.
    public var quoteRefs: [QuoteRef]?
    /// 随提问一起发出去的图片 / 附件缩略图（对话记录里以缩略图呈现，
    /// 点图片放大、点文件下载，和 ChatGPT 网页版一致）。
    public var attachments: [MessageAttachment]?
    public init(id: String = UUID().uuidString, role: MessageRole, content: String,
                timestamp: String, model: String? = nil,
                contextType: String? = nil, contextId: String? = nil,
                quoteText: String? = nil, quoteLabel: String? = nil,
                quoteRefs: [QuoteRef]? = nil,
                attachments: [MessageAttachment]? = nil) {
        self.id = id; self.role = role; self.content = content; self.timestamp = timestamp
        self.model = model; self.contextType = contextType; self.contextId = contextId
        self.quoteText = quoteText; self.quoteLabel = quoteLabel
        self.quoteRefs = quoteRefs; self.attachments = attachments
    }
}

/// A single quoted reference attached to an AI message.
public struct QuoteRef: Codable, Identifiable, Equatable {
    public var id: String
    public var label: String
    public var page: Int
    public init(id: String = UUID().uuidString, label: String, page: Int) {
        self.id = id; self.label = label; self.page = page
    }
}

/// Live (non-persisted) quoted ink attachment shown in the AI composer. Supports
/// several consecutive citations; the image is an in-memory preview only.
/// 用户在 PDF 里选中的一段文字（选文快捷条的输入）。
public struct TextSelection: Identifiable, Equatable {
    public var id: String
    public var page: Int
    public var text: String
    /// Selection rect in the reading-area coordinate space (for anchoring the bar).
    public var anchor: CGRect?
    /// Per-line page-normalized rects (used to paint the highlight annotation).
    public var normalizedRects: [NormalizedRect]

    public init(id: String = UUID().uuidString, page: Int, text: String,
                anchor: CGRect?, normalizedRects: [NormalizedRect] = []) {
        self.id = id
        self.page = page
        self.text = text
        self.anchor = anchor
        self.normalizedRects = normalizedRects
    }
}

/// 引用附件的种类（决定对话里点缩略图的行为：放大 / 打开文件）。
public enum QuoteKind: String, Codable {
    case ink        // 手写笔迹截选
    case text       // 选中/页面文字
    case image      // 粘贴或拖入的图片
    case file       // 附件（PDF / 文本 / 其它可读文件）
    case screen     // 语音提问期间悬停页面自动截取的注意区域
}

public struct QuotedInk: Identifiable, Equatable {
    public var id: String
    public var label: String
    public var text: String?
    public var pageNumber: Int
    public var annotationId: String?
    public var image: PlatformImage?
    public var kind: QuoteKind
    /// 附件原始路径（点缩略图时用来打开/另存）。
    public var fileURL: URL?
    public init(id: String = UUID().uuidString, label: String, text: String? = nil,
                pageNumber: Int, annotationId: String? = nil, image: PlatformImage? = nil,
                kind: QuoteKind = .ink, fileURL: URL? = nil) {
        self.id = id; self.label = label; self.text = text
        self.pageNumber = pageNumber; self.annotationId = annotationId; self.image = image
        self.kind = kind; self.fileURL = fileURL
    }
    public static func == (lhs: QuotedInk, rhs: QuotedInk) -> Bool {
        lhs.id == rhs.id && lhs.text == rhs.text
    }
}

/// 发给 AI 的附件在对话记录里的最小元数据：缩略图 + 名字 + 种类。
public struct MessageAttachment: Codable, Identifiable, Equatable {
    public var id: String
    public var label: String
    public var kind: QuoteKind
    /// 压缩过的小图（base64），只用于聊天记录里显示缩略图。
    public var thumbnailBase64: String?
    public var fileName: String?
    public var filePath: String?
    public init(id: String = UUID().uuidString, label: String, kind: QuoteKind,
                thumbnailBase64: String? = nil, fileName: String? = nil,
                filePath: String? = nil) {
        self.id = id; self.label = label; self.kind = kind
        self.thumbnailBase64 = thumbnailBase64
        self.fileName = fileName; self.filePath = filePath
    }
}

public struct AIConversation: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var messages: [AIMessage]
    public var createdAt: String
    public var updatedAt: String
    public init(id: String = UUID().uuidString, title: String, messages: [AIMessage],
                createdAt: String, updatedAt: String) {
        self.id = id; self.title = title; self.messages = messages
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

public enum SearchScope: String, CaseIterable, Identifiable {
    case currentPage = "当前页"
    case allPages = "整个文档"
    public var id: String { rawValue }
}

public struct SearchResult: Identifiable, Equatable, Codable {
    public var id: Int { pageNumber }
    public var pageNumber: Int
    public var snippet: String
    public init(pageNumber: Int, snippet: String) {
        self.pageNumber = pageNumber; self.snippet = snippet
    }
}

public enum OcrStatus: Equatable {
    case idle
    case running(progress: Double)
    case done
    case failed(String)
}

/// A normalized page region (0…1, top-left origin) locating an image/formula
/// block on the page — the *index* stored at ingest, so we can re-render the
/// original pixels only when GPT Vision is actually needed.
public struct ChunkRegion: Codable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var clamped: ChunkRegion {
        let cx = min(max(x, 0), 1), cy = min(max(y, 0), 1)
        let cw = min(max(width, 0), 1 - cx), ch = min(max(height, 0), 1 - cy)
        return ChunkRegion(x: cx, y: cy, width: cw, height: ch)
    }
    public var isUsable: Bool { width > 0.001 && height > 0.001 }
}

/// One retrievable unit of the book's content for RAG (a paragraph, an OCR'd
/// figure caption, or a formula block), tagged with its page and section.
public enum ChunkKind: String, Codable { case text, image, formula }

public struct PDFChunk: Codable, Identifiable, Equatable {
    public var id: String
    public var pageNumber: Int
    /// Nearest chapter/section title at ingest time (or “第 N 页”).
    public var section: String
    public var kind: ChunkKind
    public var text: String
    public var createdAt: String
    /// Page region for image/formula chunks (index only — pixels are rendered
    /// on demand). `nil` for pure text chunks.
    public var region: ChunkRegion?
    /// Whether this visual chunk has been parsed by GPT Vision yet.
    public var visionParsed: Bool?
    /// GPT Vision output: OCR text + LaTeX + math-semantic description.
    public var visionText: String?
    /// Extracted LaTeX (subset of `visionText`) when it was a formula.
    public var latex: String?

    public init(id: String = UUID().uuidString, pageNumber: Int, section: String,
                kind: ChunkKind = .text, text: String, createdAt: String,
                region: ChunkRegion? = nil, visionParsed: Bool? = nil,
                visionText: String? = nil, latex: String? = nil) {
        self.id = id; self.pageNumber = pageNumber; self.section = section
        self.kind = kind; self.text = text; self.createdAt = createdAt
        self.region = region; self.visionParsed = visionParsed
        self.visionText = visionText; self.latex = latex
    }

    /// The text the model should see: vision output when parsed, else the
    /// ingested text (a placeholder for un-parsed visuals).
    public var effectiveText: String { visionText ?? text }
    public var isVisual: Bool { kind == .image || kind == .formula }
}

/// Structured result of on-demand GPT Vision parsing of a figure/formula crop:
/// OCR text + LaTeX + a short math-semantic description.
public struct VisionResult: Codable, Equatable {
    public var ocr: String
    public var latex: String?
    public var semantics: String
    public var isFormula: Bool

    public init(ocr: String, latex: String?, semantics: String, isFormula: Bool) {
        self.ocr = ocr; self.latex = latex; self.semantics = semantics; self.isFormula = isFormula
    }

    /// The string stored on the chunk (what the model later reads as context).
    public var storedText: String {
        var parts: [String] = []
        if isFormula { parts.append("〔公式〕") }
        if let latex, !latex.isEmpty { parts.append("LaTeX: \(latex)") }
        if !semantics.isEmpty { parts.append("语义: \(semantics)") }
        if !ocr.isEmpty && ocr != semantics { parts.append("OCR: \(ocr)") }
        return parts.isEmpty ? ocr : parts.joined(separator: " · ")
    }

    /// Parse the model's JSON reply tolerantly (fenced or embedded in text).
    public static func parse(_ text: String) -> VisionResult? {
        var s = text
        if let start = s.firstIndex(of: "{"), let end = s.lastIndex(of: "}") {
            s = String(s[start...end])
        }
        guard let data = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Fall back to treating the whole reply as OCR text.
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : VisionResult(ocr: trimmed, latex: nil,
                                                        semantics: trimmed, isFormula: false)
        }
        let ocr = (obj["ocr"] as? String) ?? ""
        let latex = obj["latex"] as? String
        let semantics = (obj["semantics"] as? String) ?? (obj["description"] as? String) ?? ""
        let isFormula = (obj["isFormula"] as? Bool) ?? (obj["formula"] as? Bool) ?? (latex?.isEmpty == false)
        if ocr.isEmpty && latex?.isEmpty != false && semantics.isEmpty { return nil }
        return VisionResult(ocr: ocr, latex: latex, semantics: semantics, isFormula: isFormula)
    }
}

public struct LumoraNotesFile: Codable {
    public var schemaVersion: Int
    public var appVersion: String
    public var pdfFileName: String
    public var pdfFilePath: String?
    public var pdfPageCount: Int
    public var isScanned: Bool
    public var outline: [OutlineItem]
    public var ocrTextByPage: [String: String]
    public var annotations: [Annotation]
    public var notes: [Note]
    public var bookmarks: [Bookmark]
    public var aiConversations: [AIConversation]
    /// Structured RAG index of the book, built once on open and reused by AI
    /// Q&A, quiz generation and section knowledge. Optional for backward
    /// compatibility with older `.lumora` files (missing key → nil).
    public var chunks: [PDFChunk]?
    /// Agent 规划出的结构化知识层（章节树 + 概念图 + 公式索引）。
    /// Optional：旧文件没有这个键 → nil，行为不变。
    public var knowledgeMap: KnowledgeMap?
    /// Size + position of the floating note panel, remembered per document so
    /// the panel reopens exactly as the user left it. Optional for backward
    /// compatibility with older `.lumora` files.
    public var notePanelFrame: NotePanelFrame?
    public var createdAt: String
    public var updatedAt: String

    public init(schemaVersion: Int = 1, appVersion: String = "1.0.0",
                pdfFileName: String, pdfFilePath: String?, pdfPageCount: Int,
                isScanned: Bool, outline: [OutlineItem], ocrTextByPage: [String: String],
                annotations: [Annotation], notes: [Note], bookmarks: [Bookmark],
                aiConversations: [AIConversation], chunks: [PDFChunk]? = nil,
                knowledgeMap: KnowledgeMap? = nil,
                notePanelFrame: NotePanelFrame? = nil,
                createdAt: String, updatedAt: String) {
        self.schemaVersion = schemaVersion; self.appVersion = appVersion
        self.pdfFileName = pdfFileName; self.pdfFilePath = pdfFilePath
        self.pdfPageCount = pdfPageCount; self.isScanned = isScanned
        self.outline = outline; self.ocrTextByPage = ocrTextByPage
        self.annotations = annotations; self.notes = notes
        self.bookmarks = bookmarks; self.aiConversations = aiConversations
        self.chunks = chunks
        self.notePanelFrame = notePanelFrame
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

// MARK: - Cross-platform raster image (no SwiftUI in Core)

#if canImport(AppKit)
import AppKit
public typealias PlatformImage = NSImage
#elseif canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#endif
