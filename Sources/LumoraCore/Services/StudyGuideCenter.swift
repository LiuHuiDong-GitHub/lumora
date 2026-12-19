import Foundation
import Combine

/// Drives the "AI 导学" experience: math-book detection, interactive test
/// generation, answer capture and the final diagnosis report. The deck is kept
/// in the PDF sidecar `<pdfBase>.lumora`.
@MainActor
public final class StudyGuideCenter: ObservableObject {
    public static let shared = StudyGuideCenter()

    public enum Status: Equatable {
        case idle          // no document / not yet analysed
        case detecting     // checking whether the book is a math text
        case notMath       // analysed: not a math book (menu hidden)
        case ready         // math book, deck available
        case generating    // building the interactive test
        case reporting     // building the diagnosis report
        case failed(String)
    }

    @Published public private(set) var status: Status = .idle
    @Published public private(set) var doc: StudyGuideDoc?
    @Published public var isShowing = false
    @Published public var activeCardID: String?
    /// A compact "AI 导学" banner before chapter 1 (virtual-page affordance).
    @Published public var showBanner = false

    private var pdfURL: URL?
    private var detectTask: Task<Void, Never>?
    private var workTask: Task<Void, Never>?

    private init() {}

    // MARK: Derived

    /// Whether the menu bar should show the "AI 导学" entry.
    public var isMathBook: Bool {
        if let doc { return doc.isMathBook }
        return status == .ready || status == .generating || status == .reporting
    }

    public var firstChapterPage: Int { doc?.firstChapterPage ?? 1 }
    public var questionCount: Int { doc?.questionCards.count ?? 0 }
    public var answeredCount: Int { doc?.answeredCount ?? 0 }
    public var isBusy: Bool { status == .detecting || status == .generating || status == .reporting }
    public var canReport: Bool { (doc?.allAnswered ?? false) && doc?.report == nil }

    // MARK: Lifecycle

    public func documentOpened(pdfURL: URL, firstChapterPage: Int) {
        detectTask?.cancel(); workTask?.cancel()
        self.pdfURL = pdfURL
        isShowing = false
        activeCardID = nil
        if let saved = StudyGuideStore.load(forPDF: pdfURL) {
            doc = saved
            status = saved.isMathBook ? .ready : .notMath
            showBanner = saved.isMathBook && !saved.completed
        } else {
            doc = nil
            status = .idle
            showBanner = false
        }
    }

    public func documentClosed() {
        detectTask?.cancel(); workTask?.cancel()
        pdfURL = nil
        doc = nil
        status = .idle
        isShowing = false
        activeCardID = nil
        showBanner = false
    }

    // MARK: Detection (filename + outline + a few chapter pages)

    public func detectIfNeeded(context: StudyBookContext) {
        guard let url = pdfURL else { return }
        if doc != nil { status = doc!.isMathBook ? .ready : .notMath; return }
        guard status == .idle || isFailed else { return }
        status = .detecting
        let ctx = context
        detectTask = Task { [weak self] in
            let verdict = await AIService.shared.detectMathBook(context: ctx)
            await MainActor.run {
                guard let self, self.pdfURL == url else { return }
                guard let verdict else {
                    self.status = .failed("无法判断本书是否含数学内容（网络或模型异常）")
                    return
                }
                var d = StudyGuideDoc(bookFileName: ctx.fileName,
                                      subject: verdict.subject,
                                      isMathBook: verdict.isMathBook,
                                      reason: verdict.reason,
                                      firstChapterPage: ctx.firstChapterPage,
                                      context: ctx.serialized(),
                                      generatedAt: Self.now(), updatedAt: Self.now())
                d.updatedAt = Self.now()
                self.doc = d
                self.status = verdict.isMathBook ? .ready : .notMath
                self.showBanner = verdict.isMathBook
                StudyGuideStore.save(d, forPDF: url)
                // 是理科书但还没有评估题 → 立刻补生成，用户点按钮就能做题。
                if verdict.isMathBook, d.cards.isEmpty {
                    self.generate()
                }
            }
        }
    }

    // MARK: Open / generate

    /// Menu entry → jump to the first injected virtual page (or generate first).
    public func open() {
        if let doc, !doc.isMathBook { return }
        if (doc?.cards.isEmpty ?? true) { generate(); return }
        isShowing = false
        dismissBannerAfterDelay()
        activeCardID = doc?.cards.first?.id
        ReaderState.shared.rebuildDisplayDocument()
        ReaderState.shared.navigate(toVirtualPage: ReaderState.shared.nearestUnansweredVirtualPageIndex())
    }

    public func close() { isShowing = false }

    /// 用户点过「AI 导学」按钮后：3 秒就把它从页面上撤掉，不再一直挂着。
    public func dismissBannerAfterDelay() {
        showBanner = false
        bannerTask?.cancel()
        bannerTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            showBanner = false
        }
    }

    @ObservationIgnored private var bannerTask: Task<Void, Never>?

    public func go(to cardID: String) { activeCardID = cardID }

    public func generate() {
        guard let url = pdfURL, let doc else { return }
        guard status != .generating else { return }
        status = .generating
        let context = doc.context
        workTask = Task { [weak self] in
            let result = await AIService.shared.generateStudyQuestions(context: context)
            await MainActor.run {
                guard let self, self.pdfURL == url else { return }
                guard let result else {
                    self.status = .failed("题目生成失败，请稍后重试")
                    return
                }
                var d = self.doc ?? doc
                if !result.subject.isEmpty { d.subject = result.subject }
                d.cards = result.cards
                d.updatedAt = Self.now()
                d.generatedAt = Self.now()
                self.doc = d
                self.status = .ready
                self.activeCardID = d.cards.first?.id
                StudyGuideStore.save(d, forPDF: url)
                ReaderState.shared.rebuildDisplayDocument()
                ReaderState.shared.navigate(toVirtualPage: 0)
            }
        }
    }

    // MARK: Answering

    public func updateAnswer(cardID: String, mutate: (inout StudyAnswer) -> Void) {
        guard let url = pdfURL, var d = doc,
              let i = d.cards.firstIndex(where: { $0.id == cardID }) else { return }
        mutate(&d.cards[i].answer)
        d.updatedAt = Self.now()
        doc = d
        StudyGuideStore.save(d, forPDF: url)
    }

    /// Memory-only update (no disk write) — used while the user types.
    public func stageAnswer(cardID: String, mutate: (inout StudyAnswer) -> Void) {
        guard var d = doc, let i = d.cards.firstIndex(where: { $0.id == cardID }) else { return }
        mutate(&d.cards[i].answer)
        doc = d
    }

    /// Flush the in-memory draft to the sidecar.
    public func persist() {
        guard let url = pdfURL, let d = doc else { return }
        StudyGuideStore.save(d, forPDF: url)
    }

    public func submit(cardID: String) {
        updateAnswer(cardID: cardID) { $0.state = .answered }
        advance(after: cardID)
    }

    /// One button for the whole deck: grade every staged answer in one go
    /// (the virtual pages show a single 提交 button instead of one per page).
    /// Returns how many questions were submitted.
    @discardableResult
    public func submitAll() -> Int {
        guard let url = pdfURL, var d = doc else { return 0 }
        var submitted = 0
        for i in d.cards.indices where d.cards[i].kind == .question {
            guard d.cards[i].answer.state == .unanswered else { continue }
            let a = d.cards[i].answer
            let hasContent = a.selectedIndex != nil
                || !a.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard hasContent else { continue }
            d.cards[i].answer.state = .answered
            submitted += 1
        }
        guard submitted > 0 else { return 0 }
        d.updatedAt = Self.now()
        doc = d
        StudyGuideStore.save(d, forPDF: url)
        ReaderState.shared.bumpDisplay()
        return submitted
    }

    /// Questions that hold an answer the learner hasn't submitted yet — drives
    /// the deck's single 提交 button.
    public var stagedAnswerCount: Int {
        guard let d = doc else { return 0 }
        return d.cards.filter { c in
            guard c.kind == .question, c.answer.state == .unanswered else { return false }
            return c.answer.selectedIndex != nil
                || !c.answer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count
    }

    /// Questions still waiting for an answer.
    public var remainingQuestionCount: Int {
        doc?.questionCards.filter { $0.answer.state == .unanswered }.count ?? 0
    }

    /// Test / preview hook: install a deck without any AI call or disk write.
    public func installDeck(_ deck: StudyGuideDoc, pdfURL: URL?) {
        self.pdfURL = pdfURL
        doc = deck
        status = deck.isMathBook ? .ready : .notMath
        activeCardID = deck.cards.first?.id
    }

    public func skip(cardID: String) {
        updateAnswer(cardID: cardID) { $0.state = .skipped }
        advance(after: cardID)
    }

    public func revealHint(cardID: String) {
        updateAnswer(cardID: cardID) { $0.hintsUsed += 1 }
    }

    private func advance(after cardID: String) {
        guard let doc else { return }
        let questions = doc.questionCards
        if let idx = questions.firstIndex(where: { $0.id == cardID }),
           idx + 1 < questions.count {
            activeCardID = questions[idx + 1].id
        } else if doc.allAnswered {
            activeCardID = doc.questionCards.last?.id
        }
    }

    // MARK: Report + chapter-1 pre-study

    public func finishAndReport() {
        guard let url = pdfURL, let doc else { return }
        guard status != .reporting else { return }
        status = .reporting
        let context = doc.context
        let qa = Self.qaSummary(doc)
        workTask = Task { [weak self] in
            let result = await AIService.shared.generateStudyReport(context: context, qa: qa)
            await MainActor.run {
                guard let self, self.pdfURL == url else { return }
                guard let result else {
                    self.status = .failed("诊断报告生成失败，请稍后重试")
                    return
                }
                var d = self.doc ?? doc
                d.report = result.report
                d.preStudy = result.preStudy
                d.completed = true
                d.updatedAt = Self.now()
                // preStudy is a virtual page *before* chapter 1 → put it first.
                var cards = d.cards.filter { $0.kind == .question }
                if !result.preStudy.isEmpty {
                    cards.insert(StudyCard(kind: .preStudy, title: "第一章前 · 前置数学与推导训练",
                                           prompt: result.preStudy), at: 0)
                }
                if !result.report.isEmpty {
                    cards.append(StudyCard(kind: .report, title: "数学能力诊断报告",
                                           prompt: result.report))
                }
                d.cards = cards
                self.doc = d
                self.status = .ready
                self.showBanner = false
                self.activeCardID = cards.first?.id
                StudyGuideStore.save(d, forPDF: url)
                ReaderState.shared.rebuildDisplayDocument()
                ReaderState.shared.navigate(toVirtualPage: 0)
            }
        }
    }

    // MARK: Helpers

    private var isFailed: Bool { if case .failed = status { return true }; return false }

    private static func now() -> String { ISO8601DateFormatter().string(from: Date()) }

    private static func qaSummary(_ doc: StudyGuideDoc) -> String {
        let qs = doc.questionCards
        var lines: [String] = []
        for (i, c) in qs.enumerated() {
            lines.append("Q\(i + 1)［\(c.title)，Level \(c.level)，\(c.questionKind?.label ?? "")，章节：\(c.chapter)］")
            lines.append("题目：\(c.prompt.replacingOccurrences(of: "\n", with: " "))")
            if let idx = c.answer.selectedIndex, idx < c.choices.count {
                lines.append("用户选择：\(c.choices[idx].text)")
            }
            if !c.answer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("用户作答：\(c.answer.text)")
            }
            if c.answer.state == .skipped { lines.append("用户状态：跳过/表示不知道") }
            lines.append("使用提示次数：\(c.answer.hintsUsed)")
            if let ref = c.referenceAnswer { lines.append("参考要点：\(ref)") }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}
