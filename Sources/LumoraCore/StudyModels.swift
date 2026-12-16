import Foundation

// MARK: - AI 导学 (Study Guide) domain models
//
// Everything here is persisted in the PDF's sidecar file `<pdfBase>.lumora`
// (JSON). The deck of cards behaves like *virtual pages* inserted before the
// book's first chapter — the original PDF is never modified.

public enum StudyCardKind: String, Codable, Equatable, Sendable {
    /// "前置数学知识 + 数学推导专项训练" virtual pages shown before chapter 1.
    case preStudy
    /// One interactive test question.
    case question
    /// Final diagnosis report.
    case report
}

public enum StudyQuestionKind: String, Codable, Equatable, Sendable {
    case singleChoice
    case shortAnswer
    case derivation

    public var label: String {
        switch self {
        case .singleChoice: return "单选题"
        case .shortAnswer:  return "简答 / 填空"
        case .derivation:   return "独立推导"
        }
    }
}

public enum StudyAnswerState: String, Codable, Equatable, Sendable {
    case unanswered, answered, skipped
}

public struct StudyChoice: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var text: String
    public init(id: String = UUID().uuidString, text: String) {
        self.id = id; self.text = text
    }
}

/// What the learner did with a question. `hintsUsed` is the number of hints
/// revealed — the report weighs independent work far above hinted work.
public struct StudyAnswer: Codable, Equatable, Sendable {
    public var selectedIndex: Int?
    public var text: String
    public var hintsUsed: Int
    public var state: StudyAnswerState

    public init(selectedIndex: Int? = nil, text: String = "",
                hintsUsed: Int = 0, state: StudyAnswerState = .unanswered) {
        self.selectedIndex = selectedIndex
        self.text = text
        self.hintsUsed = hintsUsed
        self.state = state
    }
}

public struct StudyCard: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: StudyCardKind
    /// Shown in the left rail as a "chapter title"; tapping it jumps here.
    public var title: String
    public var level: Int              // 1…3 (0 for non-question cards)
    public var chapter: String         // reference to the book chapter
    public var prompt: String          // markdown + LaTeX
    public var questionKind: StudyQuestionKind?
    public var choices: [StudyChoice]
    public var correctIndex: Int?
    public var referenceAnswer: String?
    public var hint: String?
    public var explanation: String?
    public var answer: StudyAnswer

    public init(id: String = UUID().uuidString, kind: StudyCardKind, title: String,
                level: Int = 0, chapter: String = "", prompt: String,
                questionKind: StudyQuestionKind? = nil, choices: [StudyChoice] = [],
                correctIndex: Int? = nil, referenceAnswer: String? = nil,
                hint: String? = nil, explanation: String? = nil,
                answer: StudyAnswer = StudyAnswer()) {
        self.id = id; self.kind = kind; self.title = title; self.level = level
        self.chapter = chapter; self.prompt = prompt
        self.questionKind = questionKind; self.choices = choices
        self.correctIndex = correctIndex; self.referenceAnswer = referenceAnswer
        self.hint = hint; self.explanation = explanation; self.answer = answer
    }
}

public struct StudyGuideDoc: Codable, Equatable {
    public var schemaVersion: Int
    public var bookFileName: String
    public var subject: String
    public var isMathBook: Bool
    public var reason: String
    public var firstChapterPage: Int
    /// Frozen context snapshot the agents read from (`<base>.lumora` is enough).
    public var context: String
    public var cards: [StudyCard]
    public var report: String?
    public var preStudy: String?
    public var completed: Bool
    public var generatedAt: String
    public var updatedAt: String

    public init(schemaVersion: Int = 1, bookFileName: String, subject: String = "",
                isMathBook: Bool = false, reason: String = "", firstChapterPage: Int = 1,
                context: String = "", cards: [StudyCard] = [], report: String? = nil,
                preStudy: String? = nil, completed: Bool = false,
                generatedAt: String = "", updatedAt: String = "") {
        self.schemaVersion = schemaVersion
        self.bookFileName = bookFileName
        self.subject = subject
        self.isMathBook = isMathBook
        self.reason = reason
        self.firstChapterPage = firstChapterPage
        self.context = context
        self.cards = cards
        self.report = report
        self.preStudy = preStudy
        self.completed = completed
        self.generatedAt = generatedAt
        self.updatedAt = updatedAt
    }

    public var questionCards: [StudyCard] { cards.filter { $0.kind == .question } }
    public var answeredCount: Int {
        cards.filter { $0.kind == .question && $0.answer.state != .unanswered }.count
    }
    public var allAnswered: Bool {
        let qs = questionCards
        return !qs.isEmpty && qs.allSatisfy { $0.answer.state != .unanswered }
    }
}

/// Compact snapshot handed to the detection / generation / report agents.
public struct StudyBookContext: Equatable {
    public var fileName: String
    public var pageCount: Int
    public var isScanned: Bool
    public var firstChapterPage: Int
    public var outlineLines: [String]
    public var sampleText: String
    public init(fileName: String, pageCount: Int, isScanned: Bool,
                firstChapterPage: Int, outlineLines: [String], sampleText: String) {
        self.fileName = fileName; self.pageCount = pageCount
        self.isScanned = isScanned; self.firstChapterPage = firstChapterPage
        self.outlineLines = outlineLines; self.sampleText = sampleText
    }

    /// Serialized text stored inside the sidecar and reused by every agent.
    public func serialized() -> String {
        var parts: [String] = []
        parts.append("教材文件名：\(fileName)")
        parts.append("页数：\(pageCount)　类型：\(isScanned ? "扫描版(OCR)" : "文字版")")
        if !outlineLines.isEmpty {
            parts.append("目录（章节 / 页码范围，最多 60 条）：")
            parts.append(contentsOf: outlineLines.prefix(60))
        }
        if !sampleText.isEmpty {
            parts.append("样例正文（首章若干页，可能含 OCR 误差）：")
            parts.append(String(sampleText.prefix(4000)))
        }
        return parts.joined(separator: "\n")
    }
}
