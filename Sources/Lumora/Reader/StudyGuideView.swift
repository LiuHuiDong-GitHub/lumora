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
