import SwiftUI
import LumoraCore

/// Safari-style floating ask bar pinned above the bottom of the reading area.
/// Collapsed pill → expands into a ChatGPT-style composer on tap.
public struct BottomSearchBarView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @FocusState private var focused: Bool
    @State private var text = ""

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
            if let image = reader.quotedAnnotationImage {
                // ChatGPT-style small quote chip with the cropped ink region.
                HStack(spacing: 8) {
                    Image(platform: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 52, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(l10n.t("引用笔迹")).font(.system(size: 11, weight: .semibold))
                        Text(reader.quotedAnnotationLabel ?? "")
                            .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { reader.clearQuote() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(6)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
    }

    /// There is an active quote (ink crop and/or its captured content).
    private var hasQuote: Bool {
        reader.quotedAnnotationLabel != nil
            || reader.quotedAnnotationImage != nil
            || !(reader.quotedAnnotationText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespaces).isEmpty || hasQuote
    }

    private func send() {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let quoteText = reader.quotedAnnotationText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = hasQuote
        guard !q.isEmpty || quote else { return }
        SpeechService.shared.stop()
        // Prefer the real quoted content; fall back to its label so the model at
        // least knows what was referenced.
        let context = quote
            ? ((quoteText?.isEmpty == false) ? quoteText : reader.quotedAnnotationLabel)
            : nil
        reader.sendAiMessage(q,
                             context: context,
                             quoteLabel: quote ? reader.quotedAnnotationLabel : nil)
        reader.clearQuote()
        text = ""
        focused = false
        reader.aiPanelMode = .bottom
    }
}
