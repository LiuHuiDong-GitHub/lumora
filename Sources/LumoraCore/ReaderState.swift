import Foundation
import Observation
import PDFKit

@MainActor
@Observable
public final class ReaderState {
    /// Single source of truth shared by the window and the AppKit menu bridge.
    public static let shared = ReaderState()

    // MARK: Document
    public private(set) var pdfService: PDFKitDocumentService?
    public private(set) var pdfInfo: PDFDocumentInfo
    public private(set) var outline: [OutlineItem] = []
    public private(set) var isScanned = false
    public private(set) var isLoadingDocument = false
    public private(set) var isOutlineLoading = false
    public private(set) var ocrStatus: OcrStatus = .idle
    public var hasDocument: Bool { pdfService?.document != nil }
    public var pageCount: Int { pdfInfo.pageCount }

    // MARK: Navigation
    public private(set) var currentPage = 1
    public private(set) var navigation: PageNavRequest?
    public private(set) var displayTick = 0

    // MARK: Appearance
    public var theme: BackgroundTheme = .glass
    public var sidebarVisible = true
    public var sidebarTab: SidebarTab = .outline
    public var searchFocusNonce: Int = 0

    // MARK: Search
    public func openSearch() {
        searchFocusNonce += 1
        searchScope = .allPages
        searchText = ""
        sidebarTab = .search
        sidebarVisible = true
    }
    /// The single zoom ratio shared by both the real PDF pages and the virtual
    /// study pages, so the two always scale in lockstep. A new document opens
    /// at this value.
    public static let defaultZoomScale: Double = 1.5
    public private(set) var zoomScale: Double = ReaderState.defaultZoomScale

    // MARK: Tools
    public var activeTool: ActiveTool = .none
    public private(set) var visibleTools: Set<ActiveTool> = [.draw, .text, .eraser]

    /// Ink color (persisted) — right-click the ink tool to pick red/green/blue.
    public var drawColorHex: String = "#FF3B30" {
        didSet { UserDefaults.standard.set(drawColorHex, forKey: "tool.drawColorHex") }
    }
    public var drawLineWidth: Double = 2.5

    /// Text tool color (black/blue/red/white) and size — persisted across uses.
    public var textColorHex: String = "#000000" {
        didSet { UserDefaults.standard.set(textColorHex, forKey: "tool.textColorHex") }
    }
    public var textSize: Double = 16 {
        didSet { UserDefaults.standard.set(textSize, forKey: "tool.textSize") }
    }

    // MARK: Annotations / notes / bookmarks
    public var annotations: [Annotation] = []
    public var notes: [Note] = []
    public var bookmarks: [Bookmark] = []
    public var selectedAnnotationID: String?
    public var editingNoteAnnotationID: String?

    // MARK: Search
    public var searchText = ""
    public var searchScope: SearchScope = .allPages
    public var searchResults: [SearchResult] = []

    // MARK: OCR full-text (scanned-PDF search)
    /// 0-based page index → recognized text (cached on disk by `OCRTextService`).
    public private(set) var ocrTextByPage: [Int: String] = [:]
    public private(set) var isOcrIndexing = false
    public private(set) var ocrIndexProgress: Double = 0
    private var ocrIndexToken: OCRCancelToken?

    // MARK: RAG (structured full-book index)
    /// Paragraph/page chunks covering the whole book, used as AI context on
    /// demand (Q&A, quizzes, section knowledge) and persisted in `.lumora`.
    public private(set) var pdfChunks: [PDFChunk] = []
    /// Agent 规划出的结构化知识层（概念 / 公式 / 章节树）。
    public private(set) var knowledgeMap: KnowledgeMap?
    public private(set) var isRagIndexing = false
    public private(set) var ragIndexProgress: Double = 0
    private var ragTask: Task<Void, Never>?

    // MARK: AI
    public var aiPanelMode: AiPanelMode = .collapsed {
        didSet {
            // 记住用户上次把面板停在哪（中间 / 右侧）：点底部搜索框时
            // 从**上次收缩的位置**展开，而不是永远弹回中间。
            if aiPanelMode == .bottom || aiPanelMode == .side {
                aiPanelPreferredMode = aiPanelMode
            }
        }
    }
    /// 上次展开的位置（`.bottom` 中间 / `.side` 右侧），默认中间。
    public var aiPanelPreferredMode: AiPanelMode = .bottom
    /// 输入框草稿提升到这里，两个入口（胶囊 / 面板）共用同一份内容，
    /// 这样 Esc 清空、切位置、全屏编辑都不会丢文本。
    public var aiDraft: String = ""
    public var conversations: [AIConversation] = []
    public var currentConversationID: String?
    public var isAiStreaming = false
    public var streamingMessageID: String?
    /// Consecutively-added quoted ink citations (live composer state).
    public var quotedInks: [QuotedInk] = []
    public var isRecording = false
    /// 正在按住空格做语音识别（驱动胶囊的放大动画与「悬停截图」采集）。
    public var isVoiceCapturing = false

    /// 回答的阶段（ChatGPT 的 Thinking 指示器就是靠它）。
    /// 用户按下发送后**立刻**有可见反馈，而不是空等首字。
    public enum AiStage: Equatable {
        case idle
        case retrieving   // 检索本书片段 / OCR 当前页
        case thinking     // 已发出请求，等第一个 token
        case answering    // 正在流式作答
    }
    public var aiStage: AiStage = .idle

    /// 每发一条消息 +1，AI 面板据此立刻滚到最新一条（ChatGPT 手感）。
    public var aiScrollRequest = 0

    /// 思考模式（自适应 / 深度 / 直答）。改动立即同步给服务层。
    public var reasoningMode: AIService.ReasoningMode = .auto {
        didSet { AIService.shared.reasoningMode = reasoningMode }
    }
    /// 空格「按住判定」的延时任务（点一下只展开输入框，按住才录音）。
    @ObservationIgnored public var spaceHoldTask: Task<Void, Never>?

    // MARK: Persistence
    public var notesFileURL: URL?
    /// Any change flips this true; the setter schedules a debounced auto-save
    /// to `~/Library/Application Support/Lumora/Notes/` when a file is open.
    public var isDirty = false {
        didSet { if isDirty { scheduleAutosave() } }
    }

    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    /// 正在流式输出的 AI 回答任务；切换文档时必须取消，避免串到下一个 PDF。
    @ObservationIgnored private var aiStreamCancel: Task<Void, Never>?
    /// 文档加载令牌：每次打开自增，晚到的旧加载结果靠它被丢弃。
    @ObservationIgnored private var documentLoadToken = 0

    private init() {
        pdfInfo = PDFDocumentInfo(fileName: "", fileURL: nil, pageCount: 0,
                                  isScanned: false, fileSize: 0)

        let defaults = UserDefaults.standard
        if let ink = defaults.string(forKey: "tool.drawColorHex") { drawColorHex = ink }
        if let text = defaults.string(forKey: "tool.textColorHex") { textColorHex = text }
        let size = defaults.double(forKey: "tool.textSize")
        if size >= 8, size <= 72 { textSize = size }
    }

    // MARK: - Document lifecycle

    public func open(url: URL) {
        // Flush any pending auto-save for the currently open document first, so
        // switching files never writes the new state under the old key.
        flushAutosave()
        // A brand-new PDF (never recorded before) starts with the sidebar
        // expanded; a previously opened (historical) PDF starts hidden.
        let isFirstOpen = !RecentDocuments.shared.isKnown(url)
        RecentDocuments.shared.record(url)
        // Show the loading state immediately and do the heavy PDFDocument parse,
        // scanned-detection and outline build OFF the main thread.
        isLoadingDocument = true
        isOutlineLoading = false
        pdfService = nil
        pdfInfo = PDFDocumentInfo(fileName: url.lastPathComponent, fileURL: url.path,
                                  pageCount: 0, isScanned: false, fileSize: 0)
        outline = []
        isScanned = false
        currentPage = 1
        zoomScale = ReaderState.defaultZoomScale
        sidebarVisible = isFirstOpen
        annotations = []; notes = []; bookmarks = []
        selectedAnnotationID = nil
        isDirty = false
        searchText = ""; searchResults = []
        ocrTextByPage = [:]; isOcrIndexing = false; ocrIndexProgress = 0
        ocrIndexToken?.cancel(); ocrIndexToken = nil
        pdfChunks = []; isRagIndexing = false; ragIndexProgress = 0
        knowledgeMap = nil
        ragTask?.cancel(); ragTask = nil
        aiPanelMode = .collapsed
        conversations = []; currentConversationID = nil
        quotedInks = []
        // 上一个文档的流式回答必须立刻停掉，否则第二个 PDF 会继续往里追加。
        aiStreamCancel?.cancel()
        aiStreamCancel = nil
        isAiStreaming = false
        streamingMessageID = nil
        SpeechService.shared.stop()
        ThumbnailProvider.shared.clear()
        StudyGuideCenter.shared.documentClosed()

        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0

        // 每次打开都换一个令牌：先发起的加载即使后完成也绝不覆盖当前文档的
        // 大纲 / 笔记 / AI 历史（曾经就是这里让第二个 PDF 顶着第一个 PDF 的问答）。
        documentLoadToken &+= 1
        let token = documentLoadToken

        Task.detached(priority: .userInitiated) {
            let service = PDFKitDocumentService()
            let ok = service.load(url: url)
            let scanned = ok ? service.isScanned() : false
            await MainActor.run {
                let st = ReaderState.shared
                guard st.documentLoadToken == token else { return }   // 已经被更新的打开操作取代
                guard ok, let doc = service.document else {
                    st.isLoadingDocument = false
                    return
                }
                st.pdfService = service
                st.pdfInfo = PDFDocumentInfo(fileName: url.lastPathComponent,
                                             fileURL: url.path,
                                             pageCount: doc.pageCount,
                                             isScanned: scanned,
                                             fileSize: size)
                st.isScanned = scanned
                st.currentPage = 1
                st.navigation = PageNavRequest(page: 1)
                st.isLoadingDocument = false
                // Restore previously auto-saved work (notes, annotations,
                // bookmarks, outline, AI chats) if this PDF was opened before.
                if let saved = NotesRepository.shared.load(for: url) {
                    st.applyNotesFile(saved)
                    st.notesFileURL = NotesRepository.shared.url(for: url)
                    if scanned { st.startOcr(regenerateOutline: false) }
                    st.refreshStudyGuide()
                } else if scanned {
                    st.startOcr()
                } else {
                    st.isOutlineLoading = true
                    Task.detached(priority: .utility) {
                        let items = service.buildOutline()
                        await MainActor.run {
                            let s = ReaderState.shared
                            guard s.documentLoadToken == token else { return }
                            s.outline = items
                            s.isOutlineLoading = false
                            s.refreshStudyGuide()
                        }
                    }
                }
                // Build the RAG index of the whole book once it's open.
                st.startRagIndexingIfNeeded()
            }
        }
    }

    public func closeDocument() {
        // Persist any pending edits before wiping the in-memory state.
        flushAutosave()
        pdfService = nil
        pdfInfo = PDFDocumentInfo(fileName: "", fileURL: nil, pageCount: 0,
                                  isScanned: false, fileSize: 0)
        outline = []
        isScanned = false
        currentPage = 1
        zoomScale = 1.0
        navigation = PageNavRequest(page: 1)
        annotations = []; notes = []; bookmarks = []
        selectedAnnotationID = nil
        ocrStatus = .idle
        ocrTextByPage = [:]; isOcrIndexing = false; ocrIndexProgress = 0
        ocrIndexToken?.cancel(); ocrIndexToken = nil
        pdfChunks = []; isRagIndexing = false; ragIndexProgress = 0
        ragTask?.cancel(); ragTask = nil
        aiPanelMode = .collapsed
        isDirty = false
        displayDocument = nil
        virtualPages = []
        virtualPageContentHeight = 0
        onVirtualPage = false
        StudyGuideCenter.shared.documentClosed()
    }

    public func loadSample() {
        guard let data = SampleDocumentFactory.makePDF(pageCount: 8),
              let doc = PDFDocument(data: data) else { return }
        let service = PDFKitDocumentService()
        service.document = doc
        pdfService = service
        pdfInfo = PDFDocumentInfo(fileName: "Lumora 示例文档.pdf", fileURL: nil,
                                  pageCount: doc.pageCount, isScanned: false,
                                  fileSize: Int64(data.count))
        outline = ReaderState.sampleOutline
        isScanned = false
        currentPage = 1
        zoomScale = 1.0
        navigation = PageNavRequest(page: 1)
        annotations = []; notes = []; bookmarks = []
        selectedAnnotationID = nil
        isDirty = false
        seedSampleData()
    }

    private func seedSampleData() {
        let now = ISO8601DateFormatter().string(from: Date())
        notes = [Note(pageNumber: 2, annotationId: nil,
                      content: "机器学习本质上是从数据中自动提取规律。",
                      source: .keyboard, createdAt: now, updatedAt: now)]
        bookmarks = [Bookmark(pageNumber: 3, title: "监督学习", createdAt: now)]
        updateOutlineMarkers()
    }

    // MARK: - AI 导学

    /// Compact snapshot (filename + outline + a few first-chapter pages) that
    /// the detection / generation / report agents read from.
    public func makeStudyContext() -> StudyBookContext {
        let firstChapterPage = outline.first?.pageNumber ?? 1
        var lines: [String] = []
        func walk(_ items: [OutlineItem], _ depth: Int) {
            for it in items {
                lines.append(String(repeating: "  ", count: min(depth, 2)) + "\(it.title)（p\(it.pageNumber)）")
                walk(it.children, depth + 1)
            }
        }
        walk(outline, 0)

        var sample = ""
        if let doc = pdfService?.document {
            let start = max(0, firstChapterPage - 1)
            let end = min(doc.pageCount, start + 3)
            if start < end {
                var chunks: [String] = []
                for idx in start..<end {
                    if let t = ocrTextByPage[idx], !t.isEmpty { chunks.append(t) }
                    else if let s = doc.page(at: idx)?.string, !s.isEmpty { chunks.append(s) }
                }
                sample = chunks.joined(separator: "\n")
            }
        }
        return StudyBookContext(fileName: pdfInfo.fileName, pageCount: pageCount,
                                isScanned: isScanned, firstChapterPage: firstChapterPage,
                                outlineLines: lines, sampleText: sample)
    }

    /// Called whenever a document becomes ready (or newly ready). Loads any
    /// saved deck and, when the outline is known, starts math-book detection.
    public func refreshStudyGuide() {
        guard let path = pdfInfo.fileURL else { return }
        let url = URL(fileURLWithPath: path)
        StudyGuideCenter.shared.documentOpened(pdfURL: url,
                                               firstChapterPage: outline.first?.pageNumber ?? 1)
        rebuildDisplayDocument()
        beginStudyDetectionIfReady()
    }

    /// Detection waits for the outline (and, for scanned PDFs, the OCR TOC).
    public func beginStudyDetectionIfReady() {
        guard hasDocument, !isOutlineLoading, !outline.isEmpty else { return }
        if isScanned && ocrStatus != .done { return }
        StudyGuideCenter.shared.detectIfNeeded(context: makeStudyContext())
    }

    // MARK: - Virtual study pages (injected into the PDF page flow)
    //
    // The original PDF file is never modified. We build an in-memory *display*
    // document that inserts blank pages before the first chapter; the study
    // cards are rendered on top of those blank pages, so the questions behave
    // like real pages in the continuous scroll.

    public private(set) var displayDocument: PDFDocument?
    /// Each virtual page holds one or more card ids (rendered compactly).
    public private(set) var virtualPages: [[String]] = []
    /// 0-based display index where the first virtual page sits.
    public private(set) var virtualInsertIndex: Int = 0
    public private(set) var onVirtualPage = false
    /// Logical page size (points) used to scale cards like PDF text.
    public private(set) var virtualPageSize = CGSize(width: 612, height: 792)

    public var hasVirtualPages: Bool { !virtualPages.isEmpty }
    public var virtualPageCount: Int { virtualPages.count }

    /// Real PDF page (1-based) → 0-based display index (accounts for inserted pages).
    public func displayIndex(forPDFPage page: Int) -> Int {
        let p = max(1, page)
        guard hasVirtualPages else { return p - 1 }
        return p <= virtualInsertIndex ? p - 1 : p - 1 + virtualPageCount
    }

    /// 0-based display index → real PDF page (nil when it is a virtual page).
    public func pdfPage(forDisplayIndex d: Int) -> Int? {
        guard d >= 0 else { return nil }
        guard hasVirtualPages else { return d + 1 }
        if d < virtualInsertIndex { return d + 1 }
        if d < virtualInsertIndex + virtualPageCount { return nil }
        return d - virtualPageCount + 1
    }

    public func virtualPageIndex(forDisplayIndex d: Int) -> Int? {
        guard hasVirtualPages, d >= virtualInsertIndex,
              d < virtualInsertIndex + virtualPageCount else { return nil }
        return d - virtualInsertIndex
    }

    public func virtualPageIndex(containing cardID: String) -> Int? {
        virtualPages.firstIndex { $0.contains(cardID) }
    }

    /// The virtual page holding the next unanswered question (or report).
    public func nearestUnansweredVirtualPageIndex() -> Int {
        if let doc = StudyGuideCenter.shared.doc {
            if let id = doc.cards.first(where: { $0.kind == .question && $0.answer.state == .unanswered })?.id,
               let pi = virtualPageIndex(containing: id) { return pi }
            if let id = doc.cards.first(where: { $0.kind == .report })?.id,
               let pi = virtualPageIndex(containing: id) { return pi }
        }
        return 0
    }

    /// Called by the PDF surface when the visible page changes.
    public func syncDisplayPage(_ d: Int) {
        if virtualPageIndex(forDisplayIndex: d) != nil {
            onVirtualPage = true
            let first = outline.first?.pageNumber ?? 1
            if currentPage != first { currentPage = first }
        } else if let p = pdfPage(forDisplayIndex: d) {
            onVirtualPage = false
            if currentPage != p { currentPage = p }
        }
    }

    public func navigate(toVirtualPage index: Int) {
        guard index >= 0, index < virtualPageCount else { return }
        let d = virtualInsertIndex + index
        let fallback = outline.first?.pageNumber ?? 1
        navigation = PageNavRequest(page: fallback, displayPage: d)
    }

    /// Rebuild the in-memory display document from the current study deck.
    public func rebuildDisplayDocument() {
        guard let original = pdfService?.document else {
            displayDocument = nil; virtualPages = []; onVirtualPage = false; return
        }
        let cards = StudyGuideCenter.shared.doc?.cards ?? []
        let firstChapter = max(1, outline.first?.pageNumber ?? 1)

        // Group cards into *screens* only to size the deck: the virtual pages are
        // injected as ONE tall page (preStudy + all questions + report) so the
        // reader sees a single continuous sheet with no page gaps in between.
        var screens: [[String]] = []
        for c in cards where c.kind == .preStudy { screens.append([c.id]) }
        let questions = cards.filter { $0.kind == .question }
        let perScreen = 3
        var qi = 0
        while qi < questions.count {
            screens.append(questions[qi..<min(qi + perScreen, questions.count)].map { $0.id })
            qi += perScreen
        }
        for c in cards where c.kind == .report { screens.append([c.id]) }

        let allCardIDs = screens.flatMap { $0 }

        if allCardIDs.isEmpty {
            virtualPages = []
            virtualInsertIndex = max(0, firstChapter - 1)
            displayDocument = original
            return
        }
        let insertAt = max(0, min(firstChapter - 1, original.pageCount))
        // Use the first *content* page's size (the chapter page) so the injected
        // blank page matches the book's real page width. If it were wider, PDFKit
        // would fit-to-width the blank page and the virtual page would appear
        // larger than the surrounding PDF pages.
        let contentPage = min(insertAt, max(0, original.pageCount - 1))
        let size = original.page(at: contentPage)?.bounds(for: .mediaBox).size
            ?? original.page(at: 0)?.bounds(for: .mediaBox).size
            ?? CGSize(width: 612, height: 792)
        // The deck is ONE page. Once the deck view has measured its own content
        // (last line of text + bottom margin) the page ends exactly there — no
        // blank tail. Before that first measurement we fall back to an estimate
        // (3 questions per screen, plus slack) so nothing is ever clipped.
        let deckHeight: CGFloat
        if virtualPageContentHeight > 0 {
            deckHeight = max(virtualPageContentHeight, size.height * 0.5)
        } else {
            let screenCount = ReaderState.deckScreenCount(cards: cards,
                                                          screens: screens.count,
                                                          pageSize: size)
            deckHeight = size.height * CGFloat(screenCount)
        }
        let deckSize = CGSize(width: size.width, height: deckHeight)
        virtualPageSize = deckSize

        let aug = PDFDocument()
        var di = 0
        for j in 0..<insertAt {
            if let p = original.page(at: j) { aug.insert(p, at: di); di += 1 }
        }
        if let blank = ReaderState.makeBlankPage(size: deckSize) {
            aug.insert(blank, at: di); di += 1
        }
        for j in insertAt..<original.pageCount {
            if let p = original.page(at: j) { aug.insert(p, at: di); di += 1 }
        }
        virtualInsertIndex = insertAt
        virtualPages = [allCardIDs]
        displayDocument = aug
        // 标记这是「同一份文件的虚拟页重排」，PDFView 据此**保留**当前缩放
        // 与滚动位置（否则每次重排都会跳回默认缩放，看起来就是「页面突然变大」）。
        displayDocumentRebuildToken &+= 1
    }

    /// 每次因虚拟页重排而替换 displayDocument 时自增。
    /// `PDFKitSurface` 用它区分「打开新文件」与「同文件重排」。
    public private(set) var displayDocumentRebuildToken = 0

    /// Height the deck view measured for its own content (0 = not measured yet).
    /// Set by the reader after layout; `rebuildDisplayDocument()` then trims the
    /// injected page so the last line of text is the page's bottom edge.
    public var virtualPageContentHeight: CGFloat = 0

    /// Apply a freshly measured deck height.
    ///
    /// 这里必须非常小心：`rebuildDisplayDocument()` 会换掉 PDFView 的 document，
    /// 一旦被测量抖动频繁触发，就会出现「虚拟页突然变大（缩放被重置）」+
    /// 「跳页/卡顿」。所以：
    /// · 只在高度**显著**变化时才重建（阈值 24pt 且 >2%）；
    /// · 重建防抖到 350ms，用户停止滚动/停止调整后再动手；
    /// · 高度夹在合理区间，异常测量值（比如上万 pt）直接丢弃。
    public func updateVirtualPageContentHeight(_ height: CGFloat) {
        let rounded = (height * 2).rounded() / 2
        guard rounded > 0 else { return }
        let pageHeight = max(1, virtualPageSize.height)
        // 一屏到 60 屏之间才接受，避免把整页撑成几万点。
        let lower = pageHeight * 0.35
        let upper = pageHeight * 60
        guard rounded >= lower, rounded <= upper else { return }
        let delta = abs(rounded - virtualPageContentHeight)
        guard delta > max(24, virtualPageContentHeight * 0.02) else { return }
        virtualPageContentHeight = rounded
        deckHeightTask?.cancel()
        deckHeightTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            rebuildDisplayDocument()
            bumpDisplay()
        }
    }

    @ObservationIgnored private var deckHeightTask: Task<Void, Never>?

    /// How many book-sized screens the deck's single long page should cover.
    /// `densityScreens` comes from the 3-questions-per-screen packing rule; the
    /// content estimate only ever *adds* screens, so nothing gets clipped.
    static func deckScreenCount(cards: [StudyCard], screens densityScreens: Int,
                                pageSize: CGSize) -> Int {
        guard pageSize.height > 0 else { return max(1, densityScreens) }
        // Header + submit row + inter-card spacing, plus a per-kind card height.
        var height: CGFloat = 92 + 168
        for (i, card) in cards.enumerated() {
            if i > 0 { height += 38 }
            switch card.kind {
            case .preStudy, .report:
                height += 380
            case .question:
                height += 232
                if card.questionKind == .singleChoice, !card.choices.isEmpty {
                    height += CGFloat(card.choices.count) * 52
                } else {
                    height += 196
                }
            }
        }
        let estimate = Int((height / pageSize.height).rounded(.up))
        return max(1, max(densityScreens, estimate))
    }

    /// A blank white page sized like the book's pages.
    static func makeBlankPage(size: CGSize) -> PDFPage? {        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var box = CGRect(origin: .zero, size: size)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(box)
        ctx.endPDFPage()
        ctx.closePDF()
        return PDFDocument(data: data as Data)?.page(at: 0)
    }

    // MARK: - Outline (real entries + AI 导学 virtual entries)

    /// Sidebar outline: synthetic AI 导学 entries prepended before chapter 1.
    public var displayOutline: [OutlineItem] {
        var items: [OutlineItem] = []
        guard hasVirtualPages else { return outline }
        let doc = StudyGuideCenter.shared.doc
        let firstPage = outline.first?.pageNumber ?? 1

        items.append(OutlineItem(id: "ai-study-assessment",
                                 title: "章节前 · 数学能力评估",
                                 level: 0, pageNumber: firstPage,
                                 hasBookmark: false, hasNote: false,
                                 virtualPage: nearestUnansweredVirtualPageIndex()))
        if doc?.preStudy != nil,
           let pi = virtualPages.firstIndex(where: { group in
               group.contains { id in doc?.cards.first(where: { $0.id == id })?.kind == .preStudy }
           }) {
            items.append(OutlineItem(id: "ai-study-prestudy",
                                     title: "第一章前 · 前置数学与推导训练",
                                     level: 0, pageNumber: firstPage,
                                     hasBookmark: false, hasNote: false, virtualPage: pi))
        }
        if doc?.report != nil,
           let pi = virtualPages.firstIndex(where: { group in
               group.contains { id in doc?.cards.first(where: { $0.id == id })?.kind == .report }
           }) {
            items.append(OutlineItem(id: "ai-study-report",
                                     title: "数学能力诊断报告",
                                     level: 0, pageNumber: firstPage,
                                     hasBookmark: false, hasNote: false, virtualPage: pi))
        }
        return items + outline
    }

    // MARK: - Floating note panel

    /// What the floating note panel is currently editing; nil means closed.
    public var notePanel: NotePanelTarget?
    /// Persisted panel geometry; restored from `.lumora` and debounced back to
    /// disk whenever the user moves / resizes the panel.
    public var notePanelFrame: NotePanelFrame = .default
    /// Phase driving the minimise (genie) animation: hidden → open → minimizing.
    public var notePanelPhase: NotePanelPhase = .hidden
    /// 面板当前页签；跨打开记忆，用户下次回来还在同一页。
    public var notePanelMode: NotePanelMode = .text
    /// 连续互通（iPhone / iPad 速绘、拍照、扫描）刚送来的图像，
    /// 手稿画布取走后清空；面板没开时会自动打开到手稿页。
    public var pendingInkBackdrop: Data?
    /// 最近一次收到外部设备图像的时间（用于提示动画）。
    public var lastInkDeliveryAt: Date?

    /// Open the floating panel for an ink annotation's note; creates a blank
    /// note on demand when the user actually adds content.
    public func openNotePanel(annotationID: String, page: Int) {
        guard notePanelPhase != .minimizing else { return }
        notePanel = NotePanelTarget(annotationID: annotationID, pageNumber: page)
        notePanelPhase = .open
    }

    /// Open the panel anchored to a page (right-edge marker); the page's own
    /// note is found/created by its page-level anchor id.
    public func openNotesPanel(page: Int) {
        openNotePanel(annotationID: NotePanelTarget.pageAnchor(page), page: page)
    }

    /// Close the floating panel now (no animation — used for discard paths).
    public func closeNotePanel() {
        notePanel = nil
        notePanelPhase = .hidden
    }

    /// User asked to close: minimise into the right-edge note marker with a
    /// genie animation. The panel view flushes its draft first, then calls
    /// `closeNotePanel()` when the animation ends.
    public func requestCloseNotePanel() {
        guard notePanel != nil, notePanelPhase == .open else { return }
        notePanelPhase = .minimizing
    }

    /// Persisted size + position. `frame` is expected to be already clamped by
    /// the interaction layer; it is clamped once more defensively.
    public func updateNotePanelFrame(_ frame: NotePanelFrame, bounds: CGSize? = nil) {
        notePanelFrame = bounds.map { frame.clamped(in: $0) } ?? frame
        isDirty = true
    }

    // MARK: - Notes (storage)

    /// The note bound to `target`, if one exists yet.
    public func noteDraft(for target: NotePanelTarget) -> Note? {
        if let exact = notes.first(where: { $0.annotationId == target.annotationID }) { return exact }
        guard target.isPageAnchor else { return nil }
        // Right-edge marker: edit the page's own note (the newest one) instead of
        // creating a second note for the same page.
        let pageNotes = notes(onPage: target.pageNumber)
        return pageNotes.first { $0.annotationId == nil }
            ?? pageNotes.max { $0.updatedAt < $1.updatedAt }
    }

    /// Write a full panel draft back to storage. `content` / `imageBase64s` /
    /// `strokes` describe the panel's *entire* draft, so nil or empty means the
    /// user removed that kind of content. Nothing at all ⇒ no empty note is
    /// created, and an existing note that became empty is deleted.
    @discardableResult
    public func upsertNotePanel(target: NotePanelTarget,
                                content: String?,
                                source: NoteSource?,
                                imageBase64s: [String]?,
                                strokes: [Stroke]?,
                                backdropBase64: String? = nil) -> Note? {
        let t = (content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let images = imageBase64s ?? []
        let ink = strokes ?? []
        let backdrop = backdropBase64 ?? noteDraft(for: target)?.handwritingBackdropBase64
        let existing = noteDraft(for: target)

        guard !t.isEmpty || !images.isEmpty || !ink.isEmpty || !(backdrop ?? "").isEmpty else {
            if let existing {
                notes.removeAll { $0.id == existing.id }
                updateOutlineMarkers()
                isDirty = true
            }
            return nil
        }

        let now = ISO8601DateFormatter().string(from: Date())
        if let existing, let i = notes.firstIndex(where: { $0.id == existing.id }) {
            notes[i].content = t
            if let source { notes[i].source = source }
            notes[i].imageDataBase64s = images
            notes[i].imageDataBase64 = images.first
            notes[i].handwritingStrokes = ink
            notes[i].handwritingBackdropBase64 = backdrop
            notes[i].updatedAt = now
        } else {
            let note = Note(pageNumber: target.pageNumber,
                            annotationId: target.annotationID,
                            content: t,
                            source: source ?? .keyboard,
                            imageDataBase64: images.first,
                            imageDataBase64s: images,
                            handwritingStrokes: ink,
                            handwritingBackdropBase64: backdrop,
                            createdAt: now, updatedAt: now)
            notes.append(note)
        }
        updateOutlineMarkers()
        isDirty = true
        return noteDraft(for: target)
    }

    // MARK: - Navigation

    public func navigate(to page: Int) {
        guard pageCount > 0 else { return }
        let clamped = max(1, min(pageCount, page))
        currentPage = clamped
        navigation = PageNavRequest(page: clamped)
    }

    public func syncVisiblePage(_ page: Int) {
        guard page > 0 else { return }
        if currentPage != page { currentPage = page }
    }

    public func bumpDisplay() { displayTick &+= 1 }

    // MARK: - Page gaps (double-click a gap to merge every page)

    /// When true the PDF surface draws pages edge-to-edge (0 gap), so the whole
    /// document reads as one continuous long sheet. Toggled by double-clicking
    /// the gap between any two pages — and toggled back the same way.
    public var pageGapsCollapsed = false

    /// Gap between pages in points when gaps are visible (matches
    /// `PDFKitSurface`'s page-break margins: 8 + 8).
    public static let pageGapHeight: CGFloat = 16

    public func togglePageGaps() {
        setPageGapsCollapsed(!pageGapsCollapsed)
    }

    /// 显式设置合并状态（页面层会在改动前锚定阅读位置，避免跳页）。
    public func setPageGapsCollapsed(_ collapsed: Bool) {
        guard pageGapsCollapsed != collapsed else { return }
        pageGapsCollapsed = collapsed
        bumpDisplay()
    }

    public func updateZoomDisplay(_ scale: Double) { zoomScale = scale }

    // MARK: - Tools

    public func isToolVisible(_ tool: ActiveTool) -> Bool { visibleTools.contains(tool) }

    public func tapTool(_ tool: ActiveTool) {
        guard tool != .none else { return }
        if !visibleTools.contains(tool) { visibleTools.insert(tool) }
        activeTool = (activeTool == tool) ? .none : tool
        if activeTool != .text {
            // Leaving the text tool drops any empty text box and ends editing.
            if let id = editingTextAnnotationID { deleteTextAnnotationIfEmpty(id: id) }
            editingTextAnnotationID = nil
        }
    }

    public func setToolVisible(_ tool: ActiveTool, _ visible: Bool) {
        if visible { visibleTools.insert(tool) }
        else { visibleTools.remove(tool); if activeTool == tool { activeTool = .none } }
    }

    // MARK: - Annotations

    public func addAnnotation(_ annotation: Annotation) {
        annotations.append(annotation)
        selectedAnnotationID = annotation.id
        isDirty = true
        updateOutlineMarkers()
    }

    public func deleteAnnotation(_ id: String) {
        annotations.removeAll { $0.id == id }
        notes.removeAll { $0.annotationId == id }
        if selectedAnnotationID == id { selectedAnnotationID = nil }
        if editingTextAnnotationID == id { editingTextAnnotationID = nil }
        isDirty = true
        updateOutlineMarkers()
    }

    // MARK: - Deleting notes (right-edge marker ✕)

    /// Delete one note by id. If the floating panel is editing it, the panel
    /// closes first so it can't re-save the note it just lost.
    public func deleteNote(_ id: String) {
        guard let note = notes.first(where: { $0.id == id }) else { return }
        if let t = notePanel,
           noteDraft(for: t)?.id == note.id {
            closeNotePanel()
        }
        notes.removeAll { $0.id == id }
        isDirty = true
        updateOutlineMarkers()
    }

    /// Delete every note on a page — the right-edge marker's ✕ removes the
    /// whole preview bubble. Returns how many notes were removed.
    @discardableResult
    public func deleteNotes(onPage page: Int) -> Int {
        let doomed = notes.filter { $0.pageNumber == page }
        guard !doomed.isEmpty else { return 0 }
        if let t = notePanel, t.pageNumber == page,
           let editing = noteDraft(for: t), doomed.contains(where: { $0.id == editing.id }) {
            closeNotePanel()
        }
        let ids = Set(doomed.map(\.id))
        notes.removeAll { ids.contains($0.id) }
        isDirty = true
        updateOutlineMarkers()
        return ids.count
    }

    public func annotations(onPage page: Int) -> [Annotation] {
        annotations.filter { $0.pageNumber == page }
    }

    // MARK: Text annotations

    /// The text annotation currently being edited (nil = none).
    public var editingTextAnnotationID: String?

    /// Place a text box at a normalized page position and begin editing it.
    public func addTextAnnotation(page: Int, anchor: Point, text: String = "") -> Annotation {
        let now = ISO8601DateFormatter().string(from: Date())
        let ann = Annotation(pageNumber: page, kind: .text, strokes: [], text: text,
                             anchor: anchor.clamped(), createdAt: now,
                             textColorHex: textColorHex, textSize: textSize)
        annotations.append(ann)
        selectedAnnotationID = nil
        editingTextAnnotationID = ann.id
        isDirty = true
        updateOutlineMarkers()
        return ann
    }

    public func updateTextAnnotation(id: String, text: String) {
        guard let i = annotations.firstIndex(where: { $0.id == id }) else { return }
        annotations[i].text = text
        isDirty = true
    }

    public func textAnnotations(onPage page: Int) -> [Annotation] {
        annotations.filter { $0.pageNumber == page && $0.kind == .text }
    }

    /// Delete a text box when it is left empty (e.g. eraser tap).
    public func deleteTextAnnotationIfEmpty(id: String) {
        guard let i = annotations.firstIndex(where: { $0.id == id }) else { return }
        let t = annotations[i].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if t.isEmpty { deleteAnnotation(id) }
    }

    // MARK: - Notes

    public func addNote(_ note: Note) {
        notes.append(note)
        isDirty = true
        updateOutlineMarkers()
    }

    public func updateNote(id: String, content: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[i].content = content
        notes[i].updatedAt = ISO8601DateFormatter().string(from: Date())
        isDirty = true
    }

    public func notes(onPage page: Int) -> [Note] { notes.filter { $0.pageNumber == page } }

    // MARK: - Bookmarks

    public func toggleBookmark(page: Int) {
        if let i = bookmarks.firstIndex(where: { $0.pageNumber == page }) {
            bookmarks.remove(at: i)
        } else {
            bookmarks.append(Bookmark(pageNumber: page, title: "第 \(page) 页",
                                      createdAt: ISO8601DateFormatter().string(from: Date())))
        }
        updateOutlineMarkers(); isDirty = true
    }

    public func isBookmarked(_ page: Int) -> Bool { bookmarks.contains { $0.pageNumber == page } }

    // MARK: - Outline markers

    public func updateOutlineMarkers() {
        let bm = Set(bookmarks.map(\.pageNumber))
        let nt = Set(notes.map(\.pageNumber))
        outline = outline.map { Self.recompute($0, bm, nt) }
    }

    private static func recompute(_ item: OutlineItem, _ bm: Set<Int>, _ nt: Set<Int>) -> OutlineItem {
        var copy = item
        copy.hasBookmark = bm.contains(item.pageNumber)
        copy.hasNote = nt.contains(item.pageNumber)
        copy.children = item.children.map { recompute($0, bm, nt) }
        return copy
    }

    public func toggleOutlineExpansion(id: String) {
        func toggle(_ items: inout [OutlineItem]) {
            for i in items.indices {
                if items[i].id == id { items[i].isExpanded.toggle() }
                else { toggle(&items[i].children) }
            }
        }
        toggle(&outline)
    }

    // MARK: - 目录跟随当前页

    /// 当前页所在的目录项 id（深度优先里最后一个 pageNumber ≤ 当前页的项）。
    public func currentOutlineItemID() -> String? {
        var best: String?
        func walk(_ items: [OutlineItem]) {
            for item in items {
                if item.pageNumber <= currentPage { best = item.id }
                walk(item.children)
            }
        }
        walk(outline)
        return best
    }

    /// 当前页目录项的祖先链（从根到它自己）。
    public func outlinePath(to id: String) -> [String] {
        var path: [String] = []
        func walk(_ items: [OutlineItem], trail: [String]) -> Bool {
            for item in items {
                let next = trail + [item.id]
                if item.id == id { path = next; return true }
                if walk(item.children, trail: next) { return true }
            }
            return false
        }
        _ = walk(outline, trail: [])
        return path
    }

    /// 让目录跳到当前页所在的项：必要时把祖先目录**自动展开**。
    public func revealCurrentOutlineItem() {
        guard let id = currentOutlineItemID() else { return }
        let path = outlinePath(to: id)
        guard path.count > 1 else { return }
        var changed = false
        func expand(_ items: inout [OutlineItem], ancestors: Set<String>) {
            for i in items.indices {
                if ancestors.contains(items[i].id), !items[i].isExpanded {
                    items[i].isExpanded = true
                    changed = true
                }
                expand(&items[i].children, ancestors: ancestors)
            }
        }
        expand(&outline, ancestors: Set(path.dropLast()))
        if changed { /* 展开状态是纯 UI 状态，不用写盘 */ }
    }

    // MARK: - Search

    public func runSearch() {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { searchResults = []; return }
        guard let service = pdfService else { searchResults = []; return }

        // Scanned PDFs have no text layer, so PDFKit's findString sees nothing —
        // search the OCR cache instead (and it fills in progressively while the
        // background index runs).
        if isScanned || !ocrTextByPage.isEmpty {
            let ocrResults = OCRTextService.shared.search(q, in: ocrTextByPage,
                                                          scope: searchScope, currentPage: currentPage)
            if ocrResults.isEmpty, !isScanned {
                searchResults = service.search(query: q, scope: searchScope, currentPage: currentPage)
            } else {
                searchResults = ocrResults
            }
        } else {
            searchResults = service.search(query: q, scope: searchScope, currentPage: currentPage)
        }
    }

    // MARK: - RAG index & retrieval

    /// 首屏之后多久才允许启动重活（整本索引 / 整本 OCR）。
    /// 几百 MB 的扫描书一打开就开跑全书 OCR，会把第一页的渲染挤在后面，
    /// 用户看到的就是「点了没反应」。留 3 秒让首屏先落地。
    static let backgroundWorkDelay: TimeInterval = 3.0

    /// Build the structured full-book chunk index in the background if it isn't
    /// present yet. The chunks persist into the `.lumora` file via auto-save.
    ///
    /// 现在有三处「不跟用户抢资源」的处理：
    /// ① 延迟 3 秒启动，先让首屏渲染完；
    /// ② `.background` 优先级（原来是 `.utility`），CPU 争用排在 UI 之后；
    /// ③ 扫描版先**等**逐页 OCR 索引跑完——那时整本书的页文本已经落盘，
    ///    chunk 索引直接吃缓存，几乎不花时间，也不会两份 OCR 互相打架。
    public func startRagIndexingIfNeeded() {
        guard pdfChunks.isEmpty, !isRagIndexing, let path = pdfInfo.fileURL else { return }
        let url = URL(fileURLWithPath: path)
        let token = documentLoadToken
        let scanned = isScanned
        let focusPage = max(0, currentPage - 1)
        isRagIndexing = true
        ragIndexProgress = 0
        ragTask?.cancel()
        ragTask = Task.detached(priority: .background) {
            try? await Task.sleep(nanoseconds: UInt64(ReaderState.backgroundWorkDelay * 1_000_000_000))
            if Task.isCancelled { await ReaderState.shared.finishRagIndexing(); return }

            if scanned {
                // 等全文 OCR 索引结束（最多等 3 分钟），期间每秒看一眼。
                for _ in 0..<180 {
                    if Task.isCancelled { break }
                    let indexing = await MainActor.run { ReaderState.shared.isOcrIndexing }
                    if !indexing { break }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            if Task.isCancelled { await ReaderState.shared.finishRagIndexing(); return }

            let service = PDFKitDocumentService()
            let chunks = service.extractChunks(
                url: url,
                priorityPages: [focusPage],   // 用户正看的那页先 OCR
                onProgress: { p in Task { @MainActor in ReaderState.shared.ragIndexProgress = p } },
                isCancelled: { Task.isCancelled })
            await MainActor.run {
                let s = ReaderState.shared
                guard s.documentLoadToken == token else { return }
                guard !Task.isCancelled else { s.isRagIndexing = false; return }
                s.pdfChunks = chunks
                s.isRagIndexing = false
                s.ragIndexProgress = 1
                // 分块一就绪就把结构化知识层建好（本地、毫秒级），
                // 之后每次提问的检索都能用上章节树与概念图。
                s.rebuildKnowledgeMap()
                if !chunks.isEmpty { s.isDirty = true }   // persist to .lumora
            }
        }
    }

    /// 索引任务被取消时复位状态位（否则 UI 会永远停在「索引中」）。
    private func finishRagIndexing() {
        isRagIndexing = false
    }

    /// Keyword-scored retrieval over the book chunks (top-N by term overlap).
    /// This is what AI Q&A, quiz generation and section knowledge call to pull
    /// the most relevant passages on demand — the app's “RAG read”.
    public func ragSearch(_ query: String, limit: Int = 5) -> [PDFChunk] {
        KnowledgeAugmentedRetriever.search(query, chunks: pdfChunks,
                                          map: knowledgeMap, limit: limit)
    }

    /// 重建知识层（RAG 索引完成 / 加载 .lumora 后调用）。
    public func rebuildKnowledgeMap() {
        guard !pdfChunks.isEmpty else { knowledgeMap = nil; return }
        knowledgeMap = KnowledgeMapBuilder.build(from: pdfChunks, outline: outline)
    }

    static func ragSearch(in chunks: [PDFChunk], query: String, limit: Int) -> [PDFChunk] {
        let terms = ragTerms(query)
        guard !terms.isEmpty, !chunks.isEmpty else { return [] }
        var scored: [(chunk: PDFChunk, score: Int)] = []
        for chunk in chunks {
            // Un-parsed visuals only hold a placeholder — skip until GPT Vision
            // has actually read them (on demand).
            if chunk.isVisual, chunk.visionParsed != true { continue }
            let lower = chunk.effectiveText.lowercased()
            var score = 0
            for t in terms where lower.contains(t) { score += 1 }
            if score > 0 { scored.append((chunk, score)) }
        }
        return scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.chunk.pageNumber < $1.chunk.pageNumber }
            .prefix(limit)
            .map(\.chunk)
    }

    /// Query terms: words split on whitespace/punctuation, plus CJK 2-grams so
    /// Chinese questions match without a word segmenter.
    static func ragTerms(_ query: String) -> [String] {
        let lowered = query.lowercased()
        let seps = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters).union(.symbols)
        var terms = Set<String>()
        for word in lowered.components(separatedBy: seps) where !word.isEmpty {
            let chars = Array(word)
            if chars.count >= 2 { terms.insert(word) }
            if chars.count >= 2 {
                for i in 0..<(chars.count - 1) { terms.insert(String(chars[i...i + 1])) }
            }
        }
        return Array(terms.filter { $0.count >= 2 })
    }

    // MARK: - On-demand GPT Vision parsing (images / formulas)

    static let visionInstruction = """
    识别这张教材截图中是数学公式还是普通图片。
    - 若为公式：请给出 LaTeX，并简述其数学语义（变量、运算或考查点）。
    - 若为图片（图/表）：简述图意与关键信息。
    只输出 JSON：{"ocr":"图中文字","latex":"LaTeX（无则空串）","semantics":"简要语义/图意","isFormula":true/false}
    """

    /// Parse up to `limit` un-parsed visual (image/formula) chunks on `page` with
    /// GPT Vision, storing the structured result and persisting it into the
    /// `.lumora` file. This is the ONLY place vision is invoked at query time.
    /// 扫描页按需 OCR：只识别当前这一页，结果写进缓存并在下次提问时可用。
    /// 这是扫描版 PDF「识别不准」场景的第一道补强。
    public func ocrCurrentPageOnDemand(page: Int) {
        guard let service = pdfService, page >= 1 else { return }
        let index = page - 1
        guard ocrTextByPage[index] == nil else { return }
        guard let rects = service.document?.page(at: displayIndex(forPDFPage: page))?
            .bounds(for: .mediaBox) else { return }
        let full = ChunkRegion(x: 0, y: 0, width: 1, height: 1)
        _ = rects
        let boundURL = pdfInfo.fileURL
        Task.detached(priority: .userInitiated) {
            guard let jpeg = service.regionImageJPEG(pageNumber: page, region: full,
                                                     maxWidth: 1600),
                  let image = PlatformImage(data: jpeg),
                  let text = service.ocrImage(image),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return }
            await MainActor.run {
                let s = ReaderState.shared
                // 换文档后结果作废，绝不把上一本书的 OCR 塞进当前书。
                guard s.pdfInfo.fileURL == boundURL else { return }
                s.ocrTextByPage[index] = text
            }
        }
    }

    public func visionParseVisuals(on page: Int, limit: Int = 3) {
        guard let service = pdfService else { return }
        let targets = pdfChunks
            .filter { $0.isVisual && $0.visionParsed != true && $0.pageNumber == page }
            .prefix(limit)
        for chunk in targets {
            guard let region = chunk.region,
                  let jpeg = service.regionImageJPEG(pageNumber: chunk.pageNumber, region: region)
            else { continue }
            let id = chunk.id
            Task.detached(priority: .utility) {
                guard let result = await AIService.shared.visionParse(
                    imageJPEG: jpeg, instruction: ReaderState.visionInstruction) else { return }
                await MainActor.run {
                    let s = ReaderState.shared
                    guard let idx = s.pdfChunks.firstIndex(where: { $0.id == id }) else { return }
                    s.pdfChunks[idx].kind = result.isFormula ? .formula : .image
                    s.pdfChunks[idx].latex = result.latex
                    s.pdfChunks[idx].visionText = result.storedText
                    s.pdfChunks[idx].visionParsed = true
                    s.isDirty = true
                    _ = s.saveNotesToDisk()   // persist the parsed visual into .lumora
                }
            }
        }
    }

    /// Normalized page region covered by an ink annotation (padded a little), so
    /// it can be sent to GPT Vision when the user quotes that block.
    static func normalizedRegion(for annotation: Annotation) -> ChunkRegion? {
        var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0
        for stroke in annotation.strokes {
            for p in stroke.points {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
        }
        minX = min(minX, annotation.anchor.x); maxX = max(maxX, annotation.anchor.x)
        minY = min(minY, annotation.anchor.y); maxY = max(maxY, annotation.anchor.y)
        let pad = 0.02
        let region = ChunkRegion(x: max(0, minX - pad), y: max(0, minY - pad),
                                 width: min(1, maxX + pad) - max(0, minX - pad),
                                 height: min(1, maxY + pad) - max(0, minY - pad)).clamped
        return region.isUsable ? region : nil
    }

    // MARK: - AI

    public func currentConversation() -> AIConversation? {
        guard let id = currentConversationID else { return conversations.last }
        return conversations.first { $0.id == id }
    }

    /// Start a fresh chat session while keeping every previous conversation in
    /// the history, so the user can always hop back to an earlier thread.
    public func startNewConversation() {
        // Reuse an existing blank session instead of stacking empty ones.
        if let id = currentConversationID,
           let conv = conversations.first(where: { $0.id == id }),
           conv.messages.isEmpty {
            clearQuotes()
            return
        }
        let now = ISO8601DateFormatter().string(from: Date())
        let conv = AIConversation(title: "新会话", messages: [],
                                  createdAt: now, updatedAt: now)
        conversations.append(conv)
        currentConversationID = conv.id
        aiPanelMode = .bottom
        clearQuotes()
        isDirty = true
    }

    /// Select an earlier conversation from the history.
    public func selectConversation(_ id: String) {
        currentConversationID = id
        aiPanelMode = .bottom
    }

    /// Delete one conversation from the history. The change marks the document
    /// dirty so the debounced auto-save rewrites the matching `.lumora` file.
    public func deleteConversation(_ id: String) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        conversations.removeAll { $0.id == id }

        if currentConversationID == id || currentConversation() == nil {
            // Fall back to the most recently updated thread; with none left the
            // composer starts a fresh one on the next question.
            currentConversationID = conversations.max(by: { $0.updatedAt < $1.updatedAt })?.id
        }
        isDirty = true
    }

    // MARK: - Text selection quick actions (Ask GPT / write notes)

    /// The PDF text the user currently has selected (nil = no selection).
    public var textSelection: TextSelection?

    /// PDFView reported a new selection (or none). Cheap: the bar just re-anchors.
    public func setTextSelection(_ selection: TextSelection?) {
        guard let selection else {
            if textSelection != nil { textSelection = nil }
            return
        }
        // Ignore empty / whitespace-only selections: no bar for nothing.
        guard !selection.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            textSelection = nil
            return
        }
        if textSelection?.page != selection.page
            || textSelection?.text != selection.text
            || textSelection?.anchor != selection.anchor {
            textSelection = selection
        }
    }

    public func clearTextSelection() {
        if textSelection != nil { textSelection = nil }
    }

    /// 收到 iPhone / iPad 通过连续互通送来的速绘（PNG/TIFF/JPEG 数据）。
    /// 立刻切到手稿页并铺进画布，用户不需要再点任何东西。
    public func receiveContinuitySketch(_ data: Data) {
        pendingInkBackdrop = data
        lastInkDeliveryAt = Date()
        notePanelMode = .handwriting
        if notePanel == nil {
            openNotesPanel(page: currentPage)
        }
    }

    /// 手稿画布已经消费掉这张底图（避免重复铺）。
    public func consumePendingInkBackdrop() -> Data? {
        let data = pendingInkBackdrop
        pendingInkBackdrop = nil
        return data
    }

    /// 「标记」往返回收来的手稿：回来的图已经把纸张、底图和刚写的笔迹
    /// 烘在一起了，所以直接把图存成新底图，并把笔迹层清空（否则重影）。
    /// 面板此时通常是收起的，所以这里直接写模型，不依赖任何视图还活着。
    public func applyHandwritingBackdrop(_ data: Data, for target: NotePanelTarget) {
        let existing = noteDraft(for: target)
        _ = upsertNotePanel(target: target,
                            content: existing?.content,
                            source: .applePencil,
                            imageBase64s: existing?.imageDataBase64s ?? [],
                            strokes: [],
                            backdropBase64: data.base64EncodedString())
        notePanelMode = .handwriting
        lastInkDeliveryAt = Date()
    }

    // MARK: - 附件（粘贴 / 拖入 / 内置工具送进来的图片与文件）

    /// 粘贴或拖入的图片 → 引用附件（自动压缩到 1600px 以内）。
    public func attachImage(_ data: Data, label: String = "图片") {
        guard let image = PlatformImage(data: data) else { return }
        let quote = QuotedInk(label: label, text: nil, pageNumber: currentPage,
                              image: ImageScaler.resized(image, maxPixel: 1600), kind: .image)
        quotedInks.append(quote)
        if aiPanelMode == .collapsed { aiPanelMode = .input }
    }

    // MARK: - 语音提问：注意力 Agent（悬停记录 → 松手判定 → 结构化引用）

    /// 本轮录音期间鼠标停留出来的候选区域。注意：**悬停只记录，不当引用**，
    /// 要不要变成引用由松手后的 Agent 判定，避免把无关截图塞进上下文。
    @ObservationIgnored private var attentionCandidates: [AttentionCandidate] = []
    /// 每一页第一次进入注意力视野的时间（用来算停留时长）。
    @ObservationIgnored private var attentionFirstSeen: [Int: Date] = [:]

    /// 开始一轮语音提问：清空上一轮的注意力缓存。
    public func beginVoiceCapture() {
        attentionCandidates.removeAll()
        attentionFirstSeen.removeAll()
        isVoiceCapturing = true
    }

    /// 松开空格：停录，并把「用户到底在看哪一块」交给注意力 Agent 判定。
    ///
    /// 延迟一小拍再判断有两个原因：语音识别的最后一个 partial 结果通常比
    /// 松手晚一两百毫秒；候选区域的 OCR 也可能还在收尾。350ms 足够两者落定，
    /// 而且用户感知不到（他这时正准备开口内容确认）。
    public func endVoiceCapture() {
        isVoiceCapturing = false
        let snapshot = attentionCandidates
        let page = currentPage
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            self.finalizeAttentionQuotes(candidates: snapshot, currentPage: page)
        }
    }

    /// 语音提问期间鼠标停在某页上 → 记下「这块区域」并截图 + OCR。
    /// 同一页重复停留只更新区域、累加次数（注意力更集中），不重复塞引用。
    public func captureAttentionRegion(page: Int, normalized: Point) {
        guard let service = pdfService, page >= 1, isVoiceCapturing else { return }

        // 鼠标附近取一块（页宽 86% × 页高 42%），y 从页底算（PDF 坐标）。
        let w = 0.86, h = 0.42
        let cx = min(max(normalized.x, w / 2), 1 - w / 2)
        let topY = min(max(normalized.y, h / 2), 1 - h / 2)
        let region = ChunkRegion(x: cx - w / 2, y: max(0, 1 - topY - h / 2), width: w, height: h)
        let vertical: String = topY < 0.34 ? "页面上部" : (topY > 0.66 ? "页面下部" : "页面中部")

        let now = Date()
        let firstSeen = attentionFirstSeen[page] ?? now
        attentionFirstSeen[page] = firstSeen

        if let i = attentionCandidates.firstIndex(where: { $0.page == page }) {
            attentionCandidates[i].region = region
            attentionCandidates[i].vertical = vertical
            attentionCandidates[i].captureCount += 1
        } else {
            attentionCandidates.append(
                AttentionCandidate(page: page, region: region, vertical: vertical,
                                   firstSeenAt: firstSeen, captureCount: 1))
        }

        Task.detached(priority: .userInitiated) {
            guard let jpeg = service.regionImageJPEG(pageNumber: page, region: region) else { return }
            let image = PlatformImage(data: jpeg)
            let ocr = image.flatMap { service.ocrImage($0) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            await MainActor.run {
                let s = ReaderState.shared
                guard let i = s.attentionCandidates.firstIndex(where: { $0.page == page }) else { return }
                if let image { s.attentionCandidates[i].image = image }
                if let ocr, !ocr.isEmpty { s.attentionCandidates[i].ocrText = ocr }
            }
        }
    }

    /// 松手后的判定 + 落引用。Agent 说「相关」才加，最多两块。
    public func finalizeAttentionQuotes(candidates: [AttentionCandidate], currentPage: Int) {
        defer { attentionCandidates.removeAll(); attentionFirstSeen.removeAll() }
        guard !candidates.isEmpty else { return }

        let question = aiDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let decisions = AttentionAgent.evaluate(question: question,
                                                candidates: candidates,
                                                currentPage: currentPage)
        guard !decisions.isEmpty else { return }

        for decision in decisions.prefix(2) {
            let label = "注意区域 · 第 \(decision.candidate.page) 页"
            let text = decision.structuredSummary
            if let i = quotedInks.firstIndex(where: { $0.label == label }) {
                quotedInks[i].text = text
                if let image = decision.candidate.image { quotedInks[i].image = image }
            } else {
                quotedInks.append(QuotedInk(label: label, text: text,
                                            pageNumber: decision.candidate.page,
                                            image: decision.candidate.image,
                                            kind: .screen))
            }
        }
        // 引用挂上去之后把输入框展开，让用户看见「引了哪一块」再发送。
        if aiPanelMode == .collapsed { aiPanelMode = .input }
        AIService.shared.prewarm()
    }

    /// 从系统剪贴板取图（回形针按钮用）：有图片就当附件，没有就忽略。
    public func attachImageFromClipboard() {
        #if canImport(AppKit)
        let pb = NSPasteboard.general
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pb.data(forType: type) {
                attachImage(data, label: "粘贴的图片")
                return
            }
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           !urls.isEmpty {
            urls.forEach { attachFile($0) }
            return
        }
        // 兜底：截图剪贴板常常是 tiff 变体，显式类型查不到，统一用 NSImage 兜住。
        if let image = NSImage(pasteboard: pb),
           let tiff = image.tiffRepresentation {
            attachImage(tiff, label: "粘贴的图片")
        }
        #endif
    }

    /// 粘贴或拖入的文件 → 引用附件。可读文本（txt/md/PDF）会顺带抽出正文，
    /// 这样模型即使看不到文件本身也能回答内容相关问题。
    public func attachFile(_ url: URL) {
        let name = url.lastPathComponent
        var text: String?
        if url.pathExtension.lowercased() == "pdf" {
            if let doc = PDFDocument(url: url) {
                var parts: [String] = []
                for i in 0..<min(6, doc.pageCount) {
                    if let t = doc.page(at: i)?.string, !t.isEmpty {
                        parts.append(t)
                    }
                    if parts.joined().count > 6000 { break }
                }
                text = parts.joined(separator: "\n\n")
            }
        } else if let raw = try? String(contentsOf: url, encoding: .utf8) {
            text = String(raw.prefix(8000))
        }
        let quote = QuotedInk(label: name, text: text, pageNumber: currentPage,
                              kind: .file, fileURL: url)
        quotedInks.append(quote)
        if aiPanelMode == .collapsed { aiPanelMode = .input }
    }

    /// 「Ask GPT」：把选中的内容作为引用送进 AI 面板的输入框。
    ///
    /// 引用的是**内容本身**，不是「第几页」这种元信息：
    /// - 能取到文字 → 引用文字，并同时附一张选中片段的缩略图（视觉模型可用）；
    /// - 文字不可识别（扫描页、公式、图形）→ 引用选中片段的**截图**，尽力 OCR 补文字。
    public func quoteTextSelection(page: Int, text: String, rects: [NormalizedRect] = []) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        textSelection = nil
        aiPanelMode = .input

        if !trimmed.isEmpty {
            let quote = QuotedInk(label: "选中文本 · 第 \(page) 页",
                                  text: trimmed, pageNumber: page, annotationId: nil, image: nil)
            quotedInks.append(quote)
            captureSelection(page: page, rects: rects, quoteID: quote.id, ocrFallback: false)
            return
        }

        // 没有可识别文字：用截图顶上，否则 AI 只收到一个页码，等于没引用。
        guard !rects.isEmpty else { return }
        let quote = QuotedInk(label: "选段截图 · 第 \(page) 页",
                              text: nil, pageNumber: page, annotationId: nil, image: nil)
        quotedInks.append(quote)
        captureSelection(page: page, rects: rects, quoteID: quote.id, ocrFallback: true)
    }

    /// 把选中片段的截图（以及尽力而为的 OCR 文字）补进引用。
    private func captureSelection(page: Int, rects: [NormalizedRect],
                                  quoteID: String, ocrFallback: Bool) {
        guard let service = pdfService, let region = Self.unionRegion(of: rects) else { return }
        Task.detached(priority: .userInitiated) {
            guard let jpeg = service.regionImageJPEG(pageNumber: page, region: region) else { return }
            let image = PlatformImage(data: jpeg)
            let ocr = ocrFallback
                ? image.flatMap { service.ocrImage($0) }?.trimmingCharacters(in: .whitespacesAndNewlines)
                : nil
            await MainActor.run {
                let s = ReaderState.shared
                guard let i = s.quotedInks.firstIndex(where: { $0.id == quoteID }) else { return }
                if let image { s.quotedInks[i].image = image }
                if s.quotedInks[i].text == nil, let ocr, !ocr.isEmpty {
                    s.quotedInks[i].text = "【第 \(page) 页选段截图】\n" + ocr
                }
            }
        }
    }

    /// 多行选中矩形 → 一个能直接截图的区域。
    /// 注意 `NormalizedRect` 的 y 是从页底算的（PDF 坐标），这里翻成从页顶算。
    static func unionRegion(of rects: [NormalizedRect]) -> ChunkRegion? {
        guard !rects.isEmpty else { return nil }
        var minX = 1.0, maxX = 0.0, top = 1.0, bottom = 0.0
        for r in rects {
            minX = min(minX, r.x)
            maxX = max(maxX, r.x + r.width)
            let topY = 1 - (r.y + r.height)
            let bottomY = 1 - r.y
            top = min(top, topY)
            bottom = max(bottom, bottomY)
        }
        guard maxX > minX, bottom > top else { return nil }
        let pad = 0.01
        let x = max(0, minX - pad)
        let y = max(0, top - pad)
        return ChunkRegion(x: x, y: y,
                           width: min(1, maxX + pad) - x,
                           height: min(1, bottom + pad) - y)
    }

    /// 「write notes」：在选中的文字上铺一层浅色透明涂鸦（高亮），并把它作为
    /// 笔记的锚点返回 annotation id，随后打开 write notes 让用户补内容。
    @discardableResult
    public func highlightTextSelection(page: Int, text: String?,
                                       rects: [NormalizedRect]) -> String {
        textSelection = nil
        let anchor: Point
        if let first = rects.first {
            anchor = Point(x: first.x, y: first.y).clamped()
        } else {
            anchor = Point(x: 0.5, y: 0.5)
        }
        let ann = Annotation(pageNumber: page, kind: .highlight, strokes: [],
                             text: text, anchor: anchor,
                             createdAt: ISO8601DateFormatter().string(from: Date()),
                             highlightRects: rects)
        addAnnotation(ann)
        openNotePanel(annotationID: ann.id, page: page)
        return ann.id
    }

    /// Annotations of the given kind on a page (highlights for the quick bar).
    public func annotations(onPage page: Int, kind: AnnotationKind) -> [Annotation] {
        annotations.filter { $0.pageNumber == page && $0.kind == kind }
    }

    /// Append a quote from an ink annotation (supports several consecutively):
    /// capture the page with the user's ink drawn on top, OCR it so the real
    /// text lands in the AI context, and open the composer with a compact chip.
    /// Re-quoting the same annotation is a no-op.
    public func quoteAnnotation(_ annotation: Annotation) {
        selectedAnnotationID = nil
        aiPanelMode = .input
        if let aid = quotedInks.first(where: { $0.annotationId == annotation.id }) {
            // Already quoted — just make sure it is visible.
            _ = aid
            return
        }

        let page = annotation.pageNumber
        let strokes = annotation.strokes

        // Text annotation carries its text directly; ink annotations fall back
        // to the page text layer, then the cached whole-page OCR.
        var initialText: String?
        if annotation.kind == .text,
           let t = annotation.text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            initialText = Self.quoteText(page: page, strokes: strokes, ocr: t)
        } else if let layer = pdfService?.textUnderAnnotation(annotation),
                  !layer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            initialText = Self.quoteText(page: page, strokes: strokes, ocr: layer)
        } else if let cached = ocrTextByPage[page],
                  !cached.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            initialText = Self.quoteText(page: page, strokes: strokes, ocr: cached)
        }

        let ink = QuotedInk(label: "手写笔迹截选 · 第 \(page) 页",
                            text: initialText, pageNumber: page,
                            annotationId: annotation.id, image: nil)
        quotedInks.append(ink)
        let quoteID = ink.id

        guard let service = pdfService else { return }
        let region = Self.normalizedRegion(for: annotation)
        Task.detached(priority: .userInitiated) {
            let img = service.fullPageImageWithInk(pageNumber: page, strokes: strokes, maxWidth: 1400)
            let ocrText = img.flatMap { service.ocrImage($0) }?.trimmingCharacters(in: .whitespacesAndNewlines)
            // GPT Vision (on demand): read the quoted block so a formula becomes
            // structured LaTeX + math semantics instead of raw marks.
            var visionText: String?
            if let region, let jpeg = service.regionImageJPEG(pageNumber: page, region: region) {
                visionText = await AIService.shared.visionParse(
                    imageJPEG: jpeg, instruction: ReaderState.visionInstruction)?.storedText
            }
            await MainActor.run {
                let s = ReaderState.shared
                guard let i = s.quotedInks.firstIndex(where: { $0.id == quoteID }) else { return }
                s.quotedInks[i].image = img
                if let visionText, !visionText.isEmpty {
                    let base = s.quotedInks[i].text
                        ?? Self.quoteText(page: page, strokes: strokes, ocr: "")
                    s.quotedInks[i].text = base + "\n" + visionText
                } else if s.quotedInks[i].text == nil, let ocrText, !ocrText.isEmpty {
                    s.quotedInks[i].text = Self.quoteText(page: page, strokes: strokes, ocr: ocrText)
                }
                s.aiPanelMode = .input
            }
        }
    }

    /// Build the quoted content text: ink annotation header + the page text.
    private static func quoteText(page: Int, strokes: [Stroke], ocr: String) -> String {
        "【第 \(page) 页整页截图 \(inkDescription(strokes))】\n\(ocr)"
    }

    /// Human-readable description of the user's ink marks.
    private static func inkDescription(_ strokes: [Stroke]) -> String {
        guard !strokes.isEmpty else { return "（无可见笔迹）" }
        let colors = Set(strokes.map { $0.colorHex.uppercased() }).sorted()
        let names = colors.map { hex -> String in
            switch hex {
            case "#FF3B30": return "红色"
            case "#34C759": return "绿色"
            case "#007AFF": return "蓝色"
            default: return hex
            }
        }.joined(separator: "/")
        return "(\(names)手写笔迹 \(strokes.count) 条线)"
    }

    public func removeQuote(id: String) {
        quotedInks.removeAll { $0.id == id }
    }

    public func clearQuotes() {
        quotedInks = []
    }

    public func sendAiMessage(_ text: String, context: String? = nil,
                              quoteLabel: String? = nil, quotes: [QuotedInk] = []) {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Aggregate all consecutive quotes into one context block.
        let perQuote = quotes.compactMap { q -> String? in
            let t = q.text?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let t, !t.isEmpty { return "【\(q.label)】\n\(t)" }
            return nil
        }
        let aggregated = perQuote.joined(separator: "\n\n")
        let effectiveContext = quotes.isEmpty ? context : (aggregated.isEmpty ? nil : aggregated)
        let effectiveLabel = quotes.isEmpty
            ? quoteLabel
            : (quotes.count == 1 ? quotes[0].label : "引用笔迹 · \(quotes.count) 处")
        let quote = effectiveContext?.trimmingCharacters(in: .whitespacesAndNewlines)

        let hasQuote = !(quote ?? "").isEmpty || effectiveLabel != nil || !quotes.isEmpty
        // A quote alone is enough to ask — fall back to a sensible prompt when
        // the user didn't type anything.
        if trimmed.isEmpty {
            guard hasQuote else { return }
            trimmed = "请解释我引用的这段内容。"
        }
        let now = ISO8601DateFormatter().string(from: Date())

        if currentConversationID == nil || currentConversation() == nil {
            let conv = AIConversation(title: String(trimmed.prefix(24)), messages: [],
                                      createdAt: now, updatedAt: now)
            conversations.append(conv)
            currentConversationID = conv.id
        }
        guard let convID = currentConversationID,
              let idx = conversations.firstIndex(where: { $0.id == convID }) else { return }

        // When the first user message lands in a fresh conversation, give it a
        // title drawn from the question so the history list stays meaningful.
        if conversations[idx].messages.isEmpty {
            conversations[idx].title = String(trimmed.prefix(24))
        }

        let refs: [QuoteRef]? = quotes.isEmpty
            ? nil
            : quotes.map { QuoteRef(id: $0.id, label: $0.label, page: $0.pageNumber) }

        // 图片 / 附件在聊天记录里以缩略图呈现：只带一张压到 200px 的小图，
        // 不把原图塞进 .lumora（否则文件会膨胀几十 MB）。
        let attachments: [MessageAttachment]? = quotes.isEmpty ? nil : quotes.map { q in
            let thumb = q.image.flatMap { ImageScaler.jpegData(ImageScaler.resized($0, maxPixel: 220), quality: 0.7) }
            return MessageAttachment(id: q.id, label: q.label, kind: q.kind,
                                     thumbnailBase64: thumb?.base64EncodedString(),
                                     fileName: q.fileURL?.lastPathComponent,
                                     filePath: q.fileURL?.path)
        }

        conversations[idx].messages.append(
            AIMessage(role: .user, content: trimmed, timestamp: now,
                      contextType: hasQuote ? "annotation" : nil,
                      quoteText: (quote?.isEmpty == false) ? quote : nil,
                      quoteLabel: effectiveLabel,
                      quoteRefs: refs,
                      attachments: attachments))

        // Insert an empty assistant message immediately and stream tokens into it,
        // so text appears progressively (like ChatGPT) instead of after a long wait.
        let assistantID = UUID().uuidString
        conversations[idx].messages.append(
            AIMessage(id: assistantID, role: .assistant, content: "",
                      timestamp: now, model: AIService.shared.chatModel))
        isDirty = true
        isAiStreaming = true
        streamingMessageID = assistantID
        aiStage = .retrieving
        aiScrollRequest &+= 1

        // 送进模型的上下文 = 引用内容 + （提问里没提页码时）当前页正文。
        // 扫描书没有文本层时，会退回 OCR 缓存；都没有就留空，由 Vision 兜底。
        var contextParts: [String] = []
        if let quote, !quote.isEmpty { contextParts.append(quote) }
        else if let quoteLabel { contextParts.append(quoteLabel) }
        let pageNo = currentPage
        if let pageText = currentPageText() {
            contextParts.append("【用户正在阅读：第 \(pageNo) 页】\n" + String(pageText.prefix(4000)))
        } else if isScanned {
            // 扫描版没有文本层：先把这一页 OCR 补上（下一次提问就能直接用），
            // 同时在提示里说清「当前页是图像」，让模型不要瞎猜。
            ocrCurrentPageOnDemand(page: pageNo)
            contextParts.append("【用户正在阅读：第 \(pageNo) 页（扫描图像，暂无文本层）】\n"
                                + "请优先依据用户引用的截图或选区作答；若信息不足，请明确说明需要用户框选区域。")
        }
        let aiContext: String? = contextParts.isEmpty ? nil : contextParts.joined(separator: "\n\n")
        // On-demand: read any image/formula blocks on the current page with GPT
        // Vision so figures become retrievable context (fire-and-forget; parsed
        // results persist into .lumora and feed subsequent questions).
        visionParseVisuals(on: currentPage)
        // Pull the most relevant book passages (混合检索：BM25 + 向量，RRF 融合).
        let ragSnippets = ragSearch(trimmed, limit: 5)
            .map { "【\($0.section) · 第 \($0.pageNumber) 页】\($0.effectiveText)" }
        aiStage = .thinking
        let stream = AIService.shared.streamReply(to: trimmed, context: aiContext,
                                                  ragSnippets: ragSnippets)

        aiStreamCancel?.cancel()
        // 换文档保护：这条回答只属于「提问时」那份 PDF，切换后晚到的 token 丢掉，
        // 否则新文档的 AI 面板会显示上一个 PDF 的答案（用户报的串扰 bug）。
        let boundURL = pdfInfo.fileURL
        aiStreamCancel = Task { @MainActor in
            var acc = ""
            var flushAt = Date()
            defer {
                if self.streamingMessageID == assistantID {
                    isAiStreaming = false
                    streamingMessageID = nil
                }
                if self.aiStage != .idle { self.aiStage = .idle }
                aiStreamCancel = nil
            }
            do {
                for try await delta in stream {
                    guard self.pdfInfo.fileURL == boundURL else { return }
                    let isFirstToken = acc.isEmpty
                    acc += delta
                    // 第一个 token **立刻**上屏（首字延迟最影响观感），
                    // 之后按 ~30fps 合并，既跟手又不会把主线程刷爆。
                    if isFirstToken {
                        aiStage = .answering
                        flushAt = Date()
                        Self.updateMessage(convID: convID, id: assistantID, content: acc, model: nil)
                    } else if Date().timeIntervalSince(flushAt) > 0.033 {
                        flushAt = Date()
                        Self.updateMessage(convID: convID, id: assistantID, content: acc, model: nil)
                    }
                }
                Self.updateMessage(convID: convID, id: assistantID, content: acc,
                                   model: AIService.shared.chatModel)
                aiStage = .idle
            } catch {
                let msg = acc.isEmpty ? AIService.friendlyMessage(for: error) : acc
                Self.updateMessage(convID: convID, id: assistantID, content: msg, model: nil)
                aiStage = .idle
            }
        }
    }

    private static func updateMessage(convID: String, id: String, content: String, model: String?) {
        let state = ReaderState.shared
        guard let i = state.conversations.firstIndex(where: { $0.id == convID }),
              let j = state.conversations[i].messages.firstIndex(where: { $0.id == id }) else { return }
        state.conversations[i].messages[j].content = content
        if let model { state.conversations[i].messages[j].model = model }
        state.conversations[i].updatedAt = ISO8601DateFormatter().string(from: Date())
    }

    // MARK: - OCR

    public func startOcr(regenerateOutline: Bool = true) {
        guard let path = pdfInfo.fileURL, isScanned else { return }
        let url = URL(fileURLWithPath: path)
        ocrStatus = .running(progress: 0)

        // Load any cached OCR text immediately so search works right away.
        let cached = OCRTextService.shared.loadCache(for: url)
        if !cached.isEmpty { ocrTextByPage.merge(cached) { _, new in new } }

        // 目录页 OCR（前 40 页）是打开扫描书后的第一件重活。
        // 先让首屏渲染完再开始，否则用户会觉得「点了没反应」。
        let token = documentLoadToken
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(ReaderState.backgroundWorkDelay * 1_000_000_000))
            guard self.documentLoadToken == token, self.isScanned else { return }
            self.beginOutlineOCR(url: url, regenerateOutline: regenerateOutline)
        }
    }

    /// 目录识别 + 大纲构建（真正的 OCR 重活），由 `startOcr` 延迟后调用。
    private func beginOutlineOCR(url: URL, regenerateOutline: Bool) {
        // The OCR pass loads its own PDFDocument internally — it must never
        // share pages with the on-screen PDFView (that crashes CoreGraphics).
        OCRService.shared.extractScannedOutline(pdfURL: url) { [weak self] p in
            self?.ocrStatus = .running(progress: p)
        } partial: { [weak self] items in
            guard let self, regenerateOutline, !items.isEmpty else { return }
            self.outline = items
        } onPageText: { [weak self] idx, text in
            Task { @MainActor in
                guard let self else { return }
                self.ocrTextByPage[idx] = text
                if !self.searchText.isEmpty { self.runSearch() }
            }
        } completion: { [weak self] items in
            guard let self else { return }
            if regenerateOutline, let items, !items.isEmpty { self.outline = items }
            self.ocrStatus = .done
            self.refreshStudyGuide()
            // Now OCR the remaining pages in the background for full-text search.
            self.startSearchIndexing()
        }
    }

    /// Background OCR of every not-yet-cached page so the scanned book becomes
    /// fully searchable (and cached for next open).
    public func startSearchIndexing() {
        guard let path = pdfInfo.fileURL, isScanned else { return }
        ocrIndexToken?.cancel()
        let token = OCRCancelToken()
        ocrIndexToken = token
        let url = URL(fileURLWithPath: path)
        let existing = ocrTextByPage
        let pageCount = max(1, pdfService?.document?.pageCount ?? existing.count)
        isOcrIndexing = true
        ocrIndexProgress = Double(existing.count) / Double(pageCount)

        // 用户正在看的那几页最先 OCR：翻到这一页就想要「本页搜索」时，
        // 不用等整本书跑完。
        let focus = max(0, currentPage - 1)
        let priority = [focus, focus - 1, focus + 1, focus + 2]
            .filter { $0 >= 0 && $0 < pageCount }

        Task.detached(priority: .background) { [weak self] in
            // 让首屏和目录 OCR 先跑，整本 OCR 稍后接上。
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !token.isCancelled else { return }
            // `index` loads its own PDFDocument from the URL — isolated from the
            // on-screen PDFView so the two never touch the same CGPDF pages.
            let map = OCRTextService.shared.index(
                url: url, existing: existing, priorityPages: priority,
                isCancelled: { token.isCancelled },
                onPage: { idx, text in
                    Task { @MainActor in
                        guard let self, self.ocrIndexToken === token else { return }
                        self.ocrTextByPage[idx] = text
                        if !self.searchText.isEmpty, idx % 4 == 0 { self.runSearch() }
                    }
                },
                progress: { p in
                    Task { @MainActor in
                        guard let self, self.ocrIndexToken === token else { return }
                        self.ocrIndexProgress = p
                    }
                })
            await MainActor.run {
                guard let self, self.ocrIndexToken === token else { return }
                self.ocrTextByPage = map
                self.isOcrIndexing = false
                self.ocrIndexProgress = 1
                if !self.searchText.isEmpty { self.runSearch() }
            }
        }
    }

    // MARK: - Tool / sidebar helpers (menu + Esc driven)

    /// Esc：关掉刚画完笔迹旁的「Ask GPT｜write notes」气泡。
    ///
    /// 与气泡上的红色删除按钮**语义不同**：这里只收起气泡，
    /// **笔迹原样保留**在文档里，同时退出笔迹工具回到阅读状态。
    /// 返回是否真的关掉了一个气泡（供 Esc 分层处理判断要不要继续往下走）。
    @discardableResult
    public func dismissAnnotationBubble() -> Bool {
        guard let id = selectedAnnotationID,
              let ann = annotations.first(where: { $0.id == id }),
              ann.kind == .ink else { return false }
        selectedAnnotationID = nil
        exitTool()
        return true
    }

    /// Esc: leave the current tool without hiding it.
    public func exitTool() {
        if let id = editingTextAnnotationID { deleteTextAnnotationIfEmpty(id: id) }
        editingTextAnnotationID = nil
        activeTool = .none
    }

    // MARK: - AI 面板 / 输入框交互（空格、Esc、点击外部）

    /// 空格键（或点输入框）：展开输入框，让用户直接打字。
    public func openAiComposer() {
        if aiPanelMode == .collapsed { aiPanelMode = .input }
        AIService.shared.prewarm()
    }

    /// 点底部搜索框：从**上次收缩的位置**展开（右侧还是中间）。
    public func reopenAiPanelAtPreferredPlace() {
        AIService.shared.prewarm()
        let target = aiPanelPreferredMode
        aiPanelMode = (target == .side || target == .bottom) ? target : .bottom
    }

    /// Esc：关闭输入并**清空**内容（文字 / 图片 / 引用）。
    public func dismissAiComposerClearingDraft() {
        aiPanelMode = .collapsed
        aiDraft = ""
        quotedInks.removeAll()
        textSelection = nil
        isVoiceCapturing = false
    }

    /// 点面板外空白：只收缩，内容全部保留，下次展开继续编辑。
    public func collapseAiPanelKeepingDraft() {
        aiPanelMode = .collapsed
        isVoiceCapturing = false
    }

    // MARK: - 书签放置（编辑 ▸ 加书签）

    /// 光标变成书签、等待用户在页面右侧点击。
    public var bookmarkPlacementMode = false

    public func startBookmarkPlacement() {
        bookmarkPlacementMode = true
        activeTool = .none
        editingTextAnnotationID = nil
    }

    public func cancelBookmarkPlacement() { bookmarkPlacementMode = false }

    /// 在指定页的纵向位置插入书签（anchorY 0…1，从页顶算）。
    @discardableResult
    public func addBookmark(page: Int, anchorY: Double?, title: String? = nil) -> Bookmark {
        let clean = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let bookmark = Bookmark(pageNumber: page,
                                title: clean.isEmpty ? "第 \(page) 页" : String(clean.prefix(24)),
                                createdAt: ISO8601DateFormatter().string(from: Date()),
                                anchorY: anchorY)
        bookmarks.append(bookmark)
        updateOutlineMarkers()
        isDirty = true
        bookmarkPlacementMode = false
        return bookmark
    }

    public func renameBookmark(id: String, title: String) {
        guard let i = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        bookmarks[i].title = clean.isEmpty ? "第 \(bookmarks[i].pageNumber) 页"
                                           : String(clean.prefix(24))
        updateOutlineMarkers()
        isDirty = true
    }

    public func removeBookmark(id: String) {
        bookmarks.removeAll { $0.id == id }
        updateOutlineMarkers()
        isDirty = true
    }

    /// 当前页的书签（右侧标签用），按纵向位置排序。
    public func bookmarks(onPage page: Int) -> [Bookmark] {
        bookmarks.filter { $0.pageNumber == page }
            .sorted { ($0.anchorY ?? 0) < ($1.anchorY ?? 0) }
    }

    // MARK: - 当前页文本（AI 上下文）

    /// 用户正在看的那一页的纯文本：文本层优先，扫描页取 OCR 缓存。
    /// AI 收到「当前页」上下文靠它，避免答非所问。
    public func currentPageText() -> String? { currentPageTextForTesting(page: currentPage) }

    /// 指定页的正文（越界返回 nil）。名字保留 `ForTesting` 的历史原因不再成立，
    /// 但对外语义就是「按页取可读文本」。
    public func currentPageTextForTesting(page: Int) -> String? {
        guard page >= 1 else { return nil }
        if let service = pdfService {
            let display = displayIndex(forPDFPage: page)
            if let page = service.document?.page(at: display) {
                let text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return text }
            }
        }
        if let cached = ocrTextByPage[page - 1], !cached.isEmpty { return cached }
        return nil
    }

    /// Hide all tool circles (View ▸ 全部收起 / tools menu).
    public func collapseAllTools() {
        activeTool = .none
        visibleTools = []
    }

    /// Show + select a sidebar tab (View menu shortcuts).
    public func showSidebarTab(_ tab: SidebarTab) {
        sidebarTab = tab
        sidebarVisible = true
    }

    public func toggleSidebar() { sidebarVisible.toggle() }

    // MARK: - Persistence

    public func makeNotesFile() -> LumoraNotesFile {
        let now = ISO8601DateFormatter().string(from: Date())
        return LumoraNotesFile(
            pdfFileName: pdfInfo.fileName, pdfFilePath: pdfInfo.fileURL,
            pdfPageCount: pdfInfo.pageCount, isScanned: isScanned,
            outline: outline, ocrTextByPage: [:],
            annotations: annotations, notes: notes, bookmarks: bookmarks,
            aiConversations: conversations, chunks: pdfChunks,
            knowledgeMap: knowledgeMap,
            notePanelFrame: notePanelFrame,
            createdAt: now, updatedAt: now)
    }

    public func applyNotesFile(_ file: LumoraNotesFile) {
        outline = file.outline
        annotations = file.annotations
        notes = file.notes
        bookmarks = file.bookmarks
        conversations = file.aiConversations
        // 历史跟着文档走：当前会话必须重新指向这份文档里最近的一条，
        // 否则面板会继续显示上一个 PDF 的对话。
        currentConversationID = conversations.max(by: { $0.updatedAt < $1.updatedAt })?.id
        quotedInks = []
        pdfChunks = file.chunks ?? []
        knowledgeMap = file.knowledgeMap
        if knowledgeMap == nil, !pdfChunks.isEmpty { rebuildKnowledgeMap() }
        if let frame = file.notePanelFrame { notePanelFrame = frame }
        isDirty = false
        updateOutlineMarkers()
    }

    // MARK: - Auto-save (Application Support)

    /// Debounced write; coalesces a burst of edits into one disk write.
    private func scheduleAutosave() {
        guard pdfInfo.fileURL != nil else { return }
        autosaveTask?.cancel()
        autosaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            _ = self.saveNotesToDisk()
        }
    }

    /// Write the current state to the auto-save location. Returns false when no
    /// file is open (e.g. the built-in sample).
    ///
    /// 序列化 + 写盘在后台队列（`NotesRepository`），主线程只做一次浅拷贝式的
    /// 快照，所以带几十张纸稿照片的笔记输入时也不会顿一下。
    @discardableResult
    public func saveNotesToDisk() -> Bool {
        guard let path = pdfInfo.fileURL else { return false }
        let pdf = URL(fileURLWithPath: path)
        NotesRepository.shared.save(makeNotesFile(), for: pdf)
        notesFileURL = NotesRepository.shared.url(for: pdf)
        isDirty = false
        return true
    }

    /// Flush a pending debounced auto-save immediately (before close/switch/quit).
    /// 退出/切文档必须**同步**落盘，后台异步会丢最后一次编辑。
    public func flushAutosave() {
        autosaveTask?.cancel()
        autosaveTask = nil
        guard isDirty, let path = pdfInfo.fileURL else { return }
        let pdf = URL(fileURLWithPath: path)
        NotesRepository.shared.saveSynchronously(makeNotesFile(), for: pdf)
        isDirty = false
    }

    // MARK: - Sample data

    public nonisolated static let sampleOutline: [OutlineItem] = [
        OutlineItem(id: "s1", title: "封面", level: 0, pageNumber: 1, hasBookmark: false, hasNote: false),
        OutlineItem(id: "s2", title: "第一章 机器学习概览", level: 0, pageNumber: 2, hasBookmark: false, hasNote: true, children: [
            OutlineItem(id: "s2-1", title: "1.1 什么是机器学习", level: 1, pageNumber: 2, hasBookmark: false, hasNote: true),
            OutlineItem(id: "s2-2", title: "1.2 监督学习", level: 1, pageNumber: 3, hasBookmark: true, hasNote: false),
        ]),
        OutlineItem(id: "s3", title: "第二章 线性模型", level: 0, pageNumber: 5, hasBookmark: false, hasNote: false, children: [
            OutlineItem(id: "s3-1", title: "2.1 线性回归", level: 1, pageNumber: 5, hasBookmark: false, hasNote: false),
            OutlineItem(id: "s3-2", title: "2.2 正则化", level: 1, pageNumber: 6, hasBookmark: false, hasNote: false),
        ]),
        OutlineItem(id: "s4", title: "附录", level: 0, pageNumber: 8, hasBookmark: false, hasNote: false),
    ]
}

/// Simple thread-safe cancellation flag for background OCR indexing.
final class OCRCancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
}
