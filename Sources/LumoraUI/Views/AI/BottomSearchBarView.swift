import SwiftUI
import LumoraCore

/// Safari-style floating ask bar pinned above the bottom of the reading area.
/// Collapsed pill → expands into a ChatGPT-style composer on tap.
public struct BottomSearchBarView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @FocusState private var focused: Bool
    @State private var text = ""
    /// Ink image preview popover for a quoted citation.
    @State private var previewInk: QuotedInk?

    public init() {}

    public var body: some View {
        Group {
            switch reader.aiPanelMode {
            case .collapsed:
                pill
                    .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
            case .input:
                composer
                    .transition(.scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
            case .bottom, .side:
                EmptyView()
            }
        }
        // Collapsed pill sits close to the bottom edge: only half its own row
        // height of breathing room. The expanded composer keeps the old margin.
        .padding(.bottom, reader.aiPanelMode == .collapsed ? Self.pillBottomGap : 22)
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: reader.aiPanelMode)
        .onChange(of: SpeechService.shared.transcript) { old, new in
            if !new.isEmpty {
                text = new
            }
        }
    }

    /// Half of the collapsed pill's row height.
    private static let pillBottomGap: CGFloat = 9

    // MARK: Collapsed pill (liquid glass, 25% shorter / 20% narrower)

    private var pill: some View {
        HStack(spacing: 8) {
            Button {
                SpeechService.shared.toggle()
            } label: {
                Image(systemName: SpeechService.shared.isRunning ? "waveform" : "mic")
                    .font(.system(size: 10))
                    .foregroundStyle(SpeechService.shared.isRunning ? Color.red : .secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverTipOnce(l10n.t("实时语音识别"), id: "bottom.mic")

            Button {
                SpeechService.shared.stop()
                // Open the full panel so the previous chat history is visible.
                reader.aiPanelMode = .bottom
            } label: {
                HStack(spacing: 0) {
                    Text(l10n.t("询问 Lumora，或就当前内容提问…"))
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverTipOnce(l10n.t("向 AI 提问（点击展开）") + " · " + l10n.t("Esc 键退出"), id: "bottom.ask")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 4)          // 25% less row height than before
        .frame(width: 184)              // 20% narrower than 230
        .background {
            // iPhone-style liquid glass: lighter, more translucent so the PDF
            // text underneath stays clearly visible through the capsule.
            Capsule().fill(.ultraThinMaterial.opacity(0.55))
            Capsule().fill(Color.white.opacity(0.035))
        }
        .overlay {
            Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.6)
        }
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.04), lineWidth: 0.4))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }

    // MARK: Expanded composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Consecutive quote chips flow inline (compact — never one full row
            // per citation). Tap the thumbnail to preview, the label to jump.
            if !reader.quotedInks.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(reader.quotedInks) { ink in
                        QuoteChip(ink: ink,
                                  onRemove: { reader.removeQuote(id: ink.id) },
                                  onTapImage: { previewInk = ink },
                                  onTapLabel: { reader.navigate(to: ink.pageNumber) })
                    }
                }
            }

            TextField(l10n.t("输入问题；按住空格可持续录音…"), text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1...6)
                .focused($focused)
                .onSubmit(send)

            HStack(spacing: 12) {
                Button {
                    SpeechService.shared.toggle()
                } label: {
                    Image(systemName: SpeechService.shared.isRunning ? "waveform" : "mic")
                        .font(.system(size: 14))
                        .foregroundStyle(SpeechService.shared.isRunning ? Color.red : .secondary)
                }
                .buttonStyle(.plain)
                .hoverTipOnce(l10n.t("实时语音识别"), id: "bottom.composer.mic")

                Spacer()

                Button {
                    reader.aiPanelMode = .collapsed; focused = false
                } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .hoverTipOnce(l10n.t("关闭"), id: "bottom.close")

                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(canSend ? Color.accentColor : Color.secondary.opacity(0.4), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .hoverTipOnce(l10n.t("发送"), id: "bottom.send")
            }
        }
        .padding(14)
        .frame(width: 600)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
        .shadow(color: .black.opacity(0.20), radius: 26, y: 10)
        .popover(item: $previewInk) { ink in
            InkQuotePreview(ink: ink)
        }
    }

    /// There is at least one active quote (ink crop and/or captured content).
    private var hasQuote: Bool { !reader.quotedInks.isEmpty }

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespaces).isEmpty || hasQuote
    }

    private func send() {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotes = reader.quotedInks
        guard !q.isEmpty || !quotes.isEmpty else { return }
        SpeechService.shared.stop()
        reader.sendAiMessage(q, quotes: quotes)
        reader.clearQuotes()
        text = ""
        focused = false
        reader.aiPanelMode = .bottom
    }
}

/// Compact inline citation chip: small ink thumbnail + short label + remove.
/// Tapping the thumbnail shows a preview; tapping the label jumps to the page.
private struct QuoteChip: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    let ink: QuotedInk
    let onRemove: () -> Void
    let onTapImage: () -> Void
    let onTapLabel: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onTapImage) {
                if let image = ink.image {
                    Image(platform: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 30, height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12)))
                } else {
                    Image(systemName: "scribble.variable")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 24)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .buttonStyle(.plain)
            .help(l10n.t("查看引用笔迹"))

            Button(action: onTapLabel) {
                Text(ink.label)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .help(l10n.t("跳到该页"))

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(l10n.t("移除引用"))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

/// Popover preview shown when tapping a quoted-ink chip's thumbnail.
private struct InkQuotePreview: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.dismiss) private var dismiss
    let ink: QuotedInk

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ink.label)
                .font(.system(size: 12, weight: .semibold))
            if let image = ink.image {
                Image(platform: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 420, maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10)))
            } else {
                Text(l10n.t("预览生成中…"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button {
                    reader.navigate(to: ink.pageNumber)
                    dismiss()
                } label: {
                    Label(l10n.t("跳到该页"), systemImage: "arrow.right.doc")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                Spacer()
                if let text = ink.text, !text.isEmpty {
                    Text("\(text.count) 字")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(14)
    }
}
