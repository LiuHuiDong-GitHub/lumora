import SwiftUI
import LumoraCore

// MARK: - One virtual page (question / pre-study / report)

public struct StudyCardDetail: View {
    private let card: StudyCard
    @ObservedObject private var center: StudyGuideCenter
    @ObservedObject private var l10n = L10n.shared
    /// Compact layout used by the continuous virtual deck (no per-card actions —
    /// the deck owns a single 提交 button at its bottom).
    private let compact: Bool
    /// 1-based question number shown in the deck ("第 3 题").
    private let number: Int?

    @State private var selected: Int?
    @State private var text: String = ""
    @State private var writeNotesFor: StudyCard?
    @State private var persistTask: Task<Void, Never>?

    public init(card: StudyCard, center: StudyGuideCenter,
                compact: Bool = false, number: Int? = nil) {
        self.card = card
        self.center = center
        self.compact = compact
        self.number = number
    }

    public var body: some View {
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
        VStack(alignment: .leading, spacing: compact ? 14 : 16) {
            titleRow

            switch card.kind {
            case .question: questionBody
            case .preStudy, .report: MarkdownView(text: card.prompt)
            }
        }
        .padding(compact ? 0 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var titleRow: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 4) {
            HStack(spacing: 8) {
                if card.kind == .question {
                    if compact {
                        Text(number.map { l10n.t("第") + " \($0) " + l10n.t("题") }
                             ?? l10n.t("练习题"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(levelColor)
                        Text("·").foregroundStyle(.tertiary)
                        Text(card.questionKind?.label ?? "")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text("L\(card.level)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    } else {
                        Text("L\(card.level)")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(levelColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(levelColor)
                        Text(card.questionKind?.label ?? "")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        if !card.chapter.isEmpty {
                            Text(card.chapter).font(.system(size: 11)).foregroundStyle(.tertiary)
                        }
                    }
                } else {
                    Spacer()
                }
            }
            Text(card.title)
                .font(.system(size: compact ? 18 : 17, weight: .semibold))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var questionBody: some View {
        // The deck (compact) prints the prompt as plain book text with a hairline
        // rule; the AI 导学 panel keeps the softer card treatment.
        if compact {
            MarkdownView(text: card.prompt)
                .padding(.leading, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(Color.accentColor.opacity(0.20))
                        .frame(width: 2.5)
                }
        } else {
            MarkdownView(text: card.prompt)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }

        if card.questionKind == .singleChoice, !card.choices.isEmpty {
            choiceList
        } else {
            answerField
        }

        if let hint = card.hint, card.answer.hintsUsed > 0 {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.orange)
                Text(inlineMathMarkdown(hint)).font(.system(size: 12.5))
                    .lineSpacing(2)
            }
            .padding(.leading, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.orange.opacity(0.35))
                    .frame(width: 2.5)
            }
        }

        if card.answer.state != .unanswered {
            feedback
        }

        // The virtual-page deck (compact) owns a single 提交 button at its very
        // bottom, so per-card actions only exist in the full AI 导学 panel.
        if !compact {
            actionRow

            if center.canReport {
                Button(l10n.t("完成评估 · 生成数学能力诊断报告")) {
                    stageText(); center.persist(); center.finishAndReport()
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var choiceList: some View {
        VStack(spacing: 9) {
            ForEach(Array(card.choices.enumerated()), id: \.offset) { idx, choice in
                let isOn = selected == idx
                Button {
                    selected = idx
                    center.updateAnswer(cardID: card.id) { $0.selectedIndex = idx }
                } label: {
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: isOn ? "largecircle.fill.circle" : "circle")
                            .font(.system(size: 14))
                            .foregroundStyle(isOn ? Color.accentColor : Color.secondary.opacity(0.7))
                            .padding(.top, 1)
                        Text(inlineMathMarkdown(choice.text))
                            .font(.system(size: 14, weight: isOn ? .medium : .regular))
                            .lineSpacing(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 13).padding(.vertical, 11)
                    .background {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(isOn ? Color.accentColor.opacity(0.07) : Color.clear)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(isOn ? Color.accentColor.opacity(0.60)
                                               : Color.primary.opacity(0.10),
                                          lineWidth: 1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var answerField: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(card.questionKind == .derivation ? l10n.t("写下你的推导（可用 LaTeX / 文字）")
                                                  : l10n.t("写下你的回答"))
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.system(size: 13.5))
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                // A fixed height keeps the answer field from swallowing the
                // sheet's spare space (which would push 提交 to the very bottom).
                .frame(height: compact ? 116 : 96)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12)))
                .onChange(of: text) { _, _ in stageTextAndPersist() }
            if !compact {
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
    }

    @ViewBuilder private var feedback: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let correct = card.correctIndex, card.questionKind == .singleChoice {
                let ok = selected == correct
                Label(ok ? l10n.t("回答正确") : l10n.t("这道题选错了"),
                      systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ok ? Color.green : Color.red)
            } else if card.answer.state == .skipped {
                Text(l10n.t("已跳过（报告会记录为“未知”）"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if let exp = card.explanation, !exp.isEmpty {
                MarkdownView(text: exp)
            }
        }
        .padding(.leading, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(feedbackAccent.opacity(0.35))
                .frame(width: 2.5)
        }
    }

    /// Left rule colour for the feedback block.
    private var feedbackAccent: Color {
        if let correct = card.correctIndex, card.questionKind == .singleChoice {
            return selected == correct ? .green : .red
        }
        return .accentColor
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

    /// Keep the draft in memory while typing, then flush it to the sidecar after
    /// a short pause so answers survive even if the user never presses 提交.
    private func stageTextAndPersist() {
        stageText()
        persistTask?.cancel()
        persistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            center.persist()
        }
    }
}

/// One continuous white sheet holding the whole AI 导学 deck: a quiet header,
/// the questions, and — right below the last card — a single centred 提交 button.
public struct StudyDeckView: View {
    @ObservedObject private var center = StudyGuideCenter.shared
    @ObservedObject private var l10n = L10n.shared
    private let cardIDs: [String]
    /// Reports the sheet's *natural* height (last line of text → bottom edge) so
    /// the injected virtual PDF page can end exactly there instead of leaving a
    /// long blank tail below the 提交 button.
    private let onContentHeight: ((CGFloat) -> Void)?

    public init(cardIDs: [String], onContentHeight: ((CGFloat) -> Void)? = nil) {
        self.cardIDs = cardIDs
        self.onContentHeight = onContentHeight
    }

    private var cards: [StudyCard] {
        cardIDs.compactMap { id in center.doc?.cards.first(where: { $0.id == id }) }
    }

    /// 1-based question number for each card (pre-study / report get none).
    private var numbers: [String: Int] {
        var map: [String: Int] = [:]
        var n = 0
        for c in cards where c.kind == .question { n += 1; map[c.id] = n }
        return map
    }

    private var totalQuestions: Int { center.questionCount }
    private var answeredQuestions: Int { center.answeredCount }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            VStack(alignment: .leading, spacing: 38) {
                ForEach(cards) { card in
                    StudyCardDetail(card: card, center: center, compact: true,
                                    number: numbers[card.id])
                }
            }
            .padding(.top, 30)

            footer
                .padding(.top, 48)
        }
        .padding(.horizontal, 62)
        .padding(.top, 44)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white)
        .background(GeometryReader { geo in
            Color.clear.preference(key: StudyDeckHeightKey.self, value: geo.size.height)
        })
        .onPreferenceChange(StudyDeckHeightKey.self) { height in
            onContentHeight?(height)
        }
        .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous)
            .strokeBorder(Color.black.opacity(0.08)))
        .environment(\.colorScheme, .light)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(l10n.t("AI 导学 · 数学能力评估"))
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(Color.accentColor)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(center.doc?.bookFileName ?? l10n.t("当前文档"))
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                if let subject = center.doc?.subject, !subject.isEmpty {
                    Text("·").foregroundStyle(.tertiary)
                    Text(subject)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("\(l10n.t("已完成")) \(answeredQuestions) / \(totalQuestions)")
                    .font(.system(size: 11.5, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
                .padding(.top, 2)
        }
    }

    // MARK: Footer — the deck's single action

    private var footer: some View {
        VStack(spacing: 11) {
            if totalQuestions > 0 {
                HStack(spacing: 8) {
                    progressBar
                    Text(l10n.t("题目会边作答边自动保存"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }

            actionButton
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity)
    }

    private var progressBar: some View {
        let fraction = totalQuestions == 0
            ? 0 : Double(answeredQuestions) / Double(totalQuestions)
        return ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.09))
                .frame(width: 132, height: 4)
            Capsule().fill(Color.accentColor.opacity(0.80))
                .frame(width: max(4, 132 * fraction), height: 4)
        }
    }

    @ViewBuilder private var actionButton: some View {
        if center.canReport {
            Button {
                center.persist()
                center.finishAndReport()
            } label: {
                Label(l10n.t("生成数学能力诊断报告"), systemImage: "wand.and.stars")
                    .font(.system(size: 13.5, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        } else if center.stagedAnswerCount > 0 {
            Button {
                _ = center.submitAll()
            } label: {
                Text(l10n.t("提交"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .frame(minWidth: 132)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        } else if center.remainingQuestionCount > 0 {
            Text(l10n.t("作答上面的题目后，这里会出现「提交」按钮"))
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        } else {
            Text(l10n.t("全部题目已提交"))
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
        }
    }
}

/// Natural height of the deck sheet (last line of text + bottom margin), used to
/// size the injected virtual page so no blank tail is left behind.
private struct StudyDeckHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
