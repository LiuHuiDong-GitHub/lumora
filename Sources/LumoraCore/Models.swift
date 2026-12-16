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
}

/// Page-normalized point (0…1, top-left origin). Anchoring ink to a page —
/// not to screen pixels — keeps it correct across scroll, zoom and platforms.
public struct Point: Codable, Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public func clamped() -> Point {
        Point(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }
}

public struct Stroke: Codable, Identifiable, Equatable {
    public var id: String
    public var points: [Point]
    public var colorHex: String
    public var lineWidth: Double
    public init(id: String = UUID().uuidString, points: [Point],
                colorHex: String, lineWidth: Double) {
        self.id = id; self.points = points
        self.colorHex = colorHex; self.lineWidth = lineWidth
    }
}

public enum AnnotationKind: String, Codable { case ink, text }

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
    public init(id: String = UUID().uuidString, pageNumber: Int, kind: AnnotationKind,
                strokes: [Stroke], text: String? = nil, anchor: Point, createdAt: String,
                textColorHex: String? = nil, textSize: Double? = nil) {
        self.id = id; self.pageNumber = pageNumber; self.kind = kind
        self.strokes = strokes; self.text = text; self.anchor = anchor
        self.createdAt = createdAt
        self.textColorHex = textColorHex; self.textSize = textSize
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
    public var createdAt: String
    public var updatedAt: String

    private enum CodingKeys: String, CodingKey {
        case id, pageNumber, annotationId, content, source, imageDataBase64
        case imageDataBase64s, handwritingStrokes, createdAt, updatedAt
    }

    public init(id: String = UUID().uuidString, pageNumber: Int, annotationId: String?,
                content: String, source: NoteSource, imageDataBase64: String? = nil,
                imageDataBase64s: [String] = [], handwritingStrokes: [Stroke] = [],
                createdAt: String, updatedAt: String) {
        self.id = id; self.pageNumber = pageNumber; self.annotationId = annotationId
        self.content = content; self.source = source; self.imageDataBase64 = imageDataBase64
        self.imageDataBase64s = imageDataBase64s
        self.handwritingStrokes = handwritingStrokes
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
        createdAt = try c.decode(String.self, forKey: .createdAt)
        updatedAt = try c.decode(String.self, forKey: .updatedAt)
    }
}

public struct Bookmark: Codable, Identifiable, Equatable {
    public var id: String
    public var pageNumber: Int
    public var title: String
    public var createdAt: String
    public init(id: String = UUID().uuidString, pageNumber: Int, title: String, createdAt: String) {
        self.id = id; self.pageNumber = pageNumber; self.title = title; self.createdAt = createdAt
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
    public init(id: String = UUID().uuidString, role: MessageRole, content: String,
                timestamp: String, model: String? = nil,
                contextType: String? = nil, contextId: String? = nil,
                quoteText: String? = nil, quoteLabel: String? = nil) {
        self.id = id; self.role = role; self.content = content; self.timestamp = timestamp
        self.model = model; self.contextType = contextType; self.contextId = contextId
        self.quoteText = quoteText; self.quoteLabel = quoteLabel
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
    public init(id: String = UUID().uuidString, pageNumber: Int, section: String,
                kind: ChunkKind = .text, text: String, createdAt: String) {
        self.id = id; self.pageNumber = pageNumber; self.section = section
        self.kind = kind; self.text = text; self.createdAt = createdAt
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
    public var createdAt: String
    public var updatedAt: String

    public init(schemaVersion: Int = 1, appVersion: String = "1.0.0",
                pdfFileName: String, pdfFilePath: String?, pdfPageCount: Int,
                isScanned: Bool, outline: [OutlineItem], ocrTextByPage: [String: String],
                annotations: [Annotation], notes: [Note], bookmarks: [Bookmark],
                aiConversations: [AIConversation], chunks: [PDFChunk]? = nil,
                createdAt: String, updatedAt: String) {
        self.schemaVersion = schemaVersion; self.appVersion = appVersion
        self.pdfFileName = pdfFileName; self.pdfFilePath = pdfFilePath
        self.pdfPageCount = pdfPageCount; self.isScanned = isScanned
        self.outline = outline; self.ocrTextByPage = ocrTextByPage
        self.annotations = annotations; self.notes = notes
        self.bookmarks = bookmarks; self.aiConversations = aiConversations
        self.chunks = chunks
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
