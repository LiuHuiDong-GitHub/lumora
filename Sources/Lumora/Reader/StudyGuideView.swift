import SwiftUI
import AppKit
import LumoraCore
import LumoraUI

/// Full reading-area overlay that behaves like a deck of *virtual pages* placed
/// before the book's first chapter. Nothing is written into the original PDF —
/// the deck lives in the sidecar `<pdfBase>.lumora`.
struct StudyGuideOverlay: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var center = StudyGuideCenter.shared
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea()
                .onTapGesture { center.close() }

            VStack(spacing: 0) {
                header
                Divider()
                HStack(spacing: 0) {
                    rail
                    Divider()
                    detail
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: 1080, maxHeight: 760)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.22), radius: 40, y: 16)
            .padding(28)
        }
        .transition(.opacity)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "graduationcap.fill").foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(l10n.t("AI 导学 · 数学能力评估"))
                    .font(.system(size: 16, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if let doc = center.doc, !doc.questionCards.isEmpty {
                Text("\(doc.answeredCount)/\(doc.questionCards.count)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button { center.close() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var subtitle: String {
        if let d = center.doc, !d.subject.isEmpty {
            return "\(d.bookFileName)　·　\(d.subject)"
        }
        return center.doc?.bookFileName ?? l10n.t("正在准备…")
    }

    // MARK: Left rail ("chapter titles" that jump to a virtual page)

    private var rail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if center.isBusy {
                    busyRow
                }
                ForEach(center.doc?.cards ?? []) { card in
                    railRow(card)
                }
                if case .failed(let msg) = center.status { failureRow(msg) }
            }
            .padding(10)
        }
        .frame(width: 268)
        .background(Color.primary.opacity(0.03))
    }

    private func railRow(_ card: StudyCard) -> some View {
        Button { center.go(to: card.id) } label: {
            HStack(spacing: 8) {
                Image(systemName: icon(for: card))
                    .font(.system(size: 12))
                    .foregroundStyle(color(for: card))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.title)
                        .font(.system(size: 12.5, weight: center.activeCardID == card.id ? .semibold : .regular))
                        .lineLimit(2)
                    if card.kind == .question {
                        Text("Level \(card.level) · \(card.questionKind?.label ?? "")")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background {
                if center.activeCardID == card.id {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var busyRow: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(busyText).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(8)
    }

    private var busyText: String {
        switch center.status {
        case .detecting: return l10n.t("正在分析本书是否含数学内容…")
        case .generating: return l10n.t("正在生成分级测试题…")
        case .reporting: return l10n.t("正在生成诊断报告…")
        default: return l10n.t("处理中…")
        }
    }

    private func failureRow(_ msg: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(msg).font(.system(size: 11)).foregroundStyle(.red)
            Button(l10n.t("重试")) {
                if center.questionCount == 0 { center.generate() } else { center.finishAndReport() }
            }
            .font(.system(size: 11))
        }
        .padding(8)
    }

    // MARK: Detail ("current virtual page")

    @ViewBuilder private var detail: some View {
        if let card = currentCard {
            StudyCardDetail(card: card, center: center)
        } else if center.isBusy {
            VStack(spacing: 14) {
                ProgressView()
                Text(busyText).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if center.status == .notMath {
            ContentUnavailableView(l10n.t("本书不包含数学公式"),
                                   systemImage: "text.book.closed",
                                   description: Text(l10n.t("无需进行数学能力评估")))
        } else {
            ContentUnavailableView(l10n.t("暂无内容"),
                                   systemImage: "sparkles",
                                   description: Text(l10n.t("点击左侧或重新生成题目")))
        }
    }

    private var currentCard: StudyCard? {
        guard let cards = center.doc?.cards else { return nil }
        if let id = center.activeCardID, let c = cards.first(where: { $0.id == id }) { return c }
        return cards.first
    }

    private func icon(for card: StudyCard) -> String {
        switch card.kind {
        case .preStudy: return "book.pages"
        case .report:   return "chart.bar.doc.horizontal"
        case .question:
            switch card.answer.state {
            case .answered: return "checkmark.circle.fill"
            case .skipped:  return "forward.circle"
            case .unanswered: return "circle"
            }
        }
    }

    private func color(for card: StudyCard) -> Color {
        if card.kind == .question {
            switch card.answer.state {
            case .answered: return .green
            case .skipped:  return .orange
            case .unanswered: return .secondary
            }
        }
        return .accentColor
    }
}

// MARK: - One virtual page (question / pre-study / report)

struct StudyCardDetail: View {
    let card: StudyCard
    @ObservedObject var center: StudyGuideCenter
    @ObservedObject private var l10n = L10n.shared
    /// Compact layout used when several questions share one virtual page.
    var compact: Bool = false

    @State private var selected: Int?
    @State private var text: String = ""
    @State private var writeNotesFor: StudyCard?

    var body: some View {
        Group {
            if compact {
                content
            } else {
                ScrollView { content }
            }
        }
        .onAppear(perform: loadAnswer)
        .onChange(of: card.id) { _, _ in loadAnswer() }
        .onDisappear { stageText(); center.persist() }
        .sheet(item: $writeNotesFor) { c in
            WriteNotesSheet(annotationID: "study-\(c.id)", pageNumber: 0) { filled in
                text = filled
                center.stageAnswer(cardID: c.id) { $0.text = filled }
                center.persist()
            }
            .environment(ReaderState.shared)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            titleRow

            switch card.kind {
            case .question: questionBody
            case .preStudy, .report: MarkdownView(text: card.prompt)
            }
        }
        .padding(compact ? 12 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var titleRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if card.kind == .question {
                    Text("L\(card.level)")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(levelColor.opacity(0.16), in: Capsule())
                        .foregroundStyle(levelColor)
                    Text(card.questionKind?.label ?? "")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                if !card.chapter.isEmpty {
                    Text(card.chapter).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
            Text(card.title).font(.system(size: 17, weight: .semibold))
        }
    }

    @ViewBuilder private var questionBody: some View {
        MarkdownView(text: card.prompt)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        if card.questionKind == .singleChoice, !card.choices.isEmpty {
            choiceList
        } else {
            answerField
        }

        if let hint = card.hint, card.answer.hintsUsed > 0 {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
                Text(inlineMathMarkdown(hint)).font(.system(size: 12.5))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        }

        if card.answer.state != .unanswered {
            feedback
        }

        actionRow

        if center.canReport {
            Button(l10n.t("完成评估 · 生成数学能力诊断报告")) {
                stageText(); center.persist(); center.finishAndReport()
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var choiceList: some View {
        VStack(spacing: 8) {
            ForEach(Array(card.choices.enumerated()), id: \.offset) { idx, choice in
                Button {
                    selected = idx
                    center.updateAnswer(cardID: card.id) { $0.selectedIndex = idx }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: selected == idx ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(selected == idx ? Color.accentColor : Color.secondary)
                        Text(inlineMathMarkdown(choice.text)).font(.system(size: 13.5))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(11)
                    .background {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(selected == idx ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.03))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var answerField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(card.questionKind == .derivation ? l10n.t("写下你的推导（可用 LaTeX / 文字）")
                                                  : l10n.t("写下你的回答"))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 90)
                .padding(8)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.09)))
                .onChange(of: text) { _, _ in stageText() }
            Button {
                writeNotesFor = card
            } label: {
                Label(l10n.t("用 write notes 手写填入"), systemImage: "square.and.pencil")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
        }
    }

    @ViewBuilder private var feedback: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let correct = card.correctIndex, card.questionKind == .singleChoice {
                let ok = selected == correct
                Text(ok ? l10n.t("回答正确") : l10n.t("这道题选错了"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ok ? .green : .red)
            } else if card.answer.state == .skipped {
                Text(l10n.t("已跳过（报告会记录为“未知”）"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if let exp = card.explanation, !exp.isEmpty {
                MarkdownView(text: exp)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            if card.hint != nil {
                Button(l10n.t("提示")) { center.revealHint(cardID: card.id) }
                    .disabled(card.answer.state != .unanswered)
            }
            Button(l10n.t("跳过")) { stageText(); center.skip(cardID: card.id) }
                .disabled(card.answer.state != .unanswered)
            Spacer()
            Button(l10n.t("提交")) {
                stageText()
                center.submit(cardID: card.id)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canSubmit)
        }
    }

    private var canSubmit: Bool {
        if card.questionKind == .singleChoice { return selected != nil }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var levelColor: Color {
        switch card.level {
        case 1: return .blue
        case 2: return .purple
        default: return .orange
        }
    }

    private func loadAnswer() {
        selected = card.answer.selectedIndex
        text = card.answer.text
    }

    private func stageText() {
        let value = text
        center.stageAnswer(cardID: card.id) { $0.text = value }
    }
}

// MARK: - Virtual pages rendered in the PDF page flow

/// Positions each virtual page group on top of its injected blank page so it
/// scrolls with the real document. Content is laid out at the page's logical
/// size and scaled to the on-screen page rect, so it zooms exactly like PDF
/// text. Re-evaluated on every scroll/zoom tick.
struct VirtualStudyLayer: View {
    @Environment(ReaderState.self) private var reader
    let bridge: PDFSurfaceBridge

    var body: some View {
        let _ = reader.displayTick   // re-layout as the surface scrolls / zooms
        ZStack(alignment: .topLeading) {
            if reader.hasVirtualPages {
                let visible = CGRect(origin: .zero, size: bridge.overlaySize())
                let logical = reader.virtualPageSize
                ForEach(Array(reader.virtualPages.enumerated()), id: \.offset) { idx, cardIDs in
                    let displayIndex = reader.virtualInsertIndex + idx
                    if let rect = bridge.rect(forDisplayIndex: displayIndex),
                       rect.intersects(visible), logical.width > 0, logical.height > 0 {
                        // Derive the scale from the injected blank page's ACTUAL
                        // on-screen rect rather than assuming `logical × scaleFactor`.
                        // `rect` already embodies PDFKit's real zoom (and any
                        // cropBox/rotation differences), so the virtual page is
                        // guaranteed to overlay its page in lock-step with the PDF
                        // — including for re-opened documents. Axis-wise scale
                        // also keeps non-uniform page boxes aligned.
                        let sx = rect.width / logical.width
                        let sy = rect.height / logical.height
                        StudyPageCard(cardIDs: cardIDs)
                            .frame(width: logical.width, height: logical.height)
                            .scaleEffect(x: sx, y: sy, anchor: .topLeading)
                            .frame(width: rect.width, height: rect.height,
                                   alignment: .topLeading)
                            .clipped()
                            .offset(x: rect.minX, y: rect.minY)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A virtual page rendered as white paper. Question pages are laid out
/// compactly (multiple questions, no inner scroll so the wheel scrolls the
/// PDF); read pages (pre-study / report) keep an internal scroll.
struct StudyPageCard: View {
    @ObservedObject var center = StudyGuideCenter.shared
    let cardIDs: [String]

    private var cards: [StudyCard] {
        cardIDs.compactMap { id in center.doc?.cards.first(where: { $0.id == id }) }
    }
    private var isQuestionPage: Bool { !cards.isEmpty && cards.allSatisfy { $0.kind == .question } }

    var body: some View {
        Group {
            if isQuestionPage {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { i, card in
                        if i > 0 { Divider() }
                        StudyCardDetail(card: card, center: center, compact: true)
                    }
                    Spacer(minLength: 0)
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(cards) { card in
                            StudyCardDetail(card: card, center: center, compact: true)
                        }
                    }
                }
            }
        }
        .background(Color.white.allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black.opacity(0.10)))
        .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        .environment(\.colorScheme, .light)
    }
}
