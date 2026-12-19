import SwiftUI
import LumoraCore
#if canImport(AppKit)
import AppKit
#endif

/// Safari-style floating ask bar pinned above the bottom of the reading area.
/// Collapsed pill → expands into a ChatGPT-style composer on tap.
///
/// 三件事都在这里收口：
/// · 空格键录音时，胶囊**实时显示**识别文字，宽度跟着文字拉伸并轻微放大；
/// · 点胶囊从「上次收缩的位置」（中间 / 右侧）展开；
/// · 输入框支持 Enter 发送、Shift+Enter 换行、6 行自适应、粘贴/拖入图片附件。
public struct BottomSearchBarView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @State private var previewInk: QuotedInk?
    @State private var visibleLines = 1
    @State private var fullScreen = false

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
        .padding(.bottom, reader.aiPanelMode == .collapsed ? Self.pillBottomGap : 22)
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: reader.aiPanelMode)
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: reader.isVoiceCapturing)
        // 语音识别的文字直接落进共享草稿：胶囊和展开面板看到的是同一份内容。
        .onChange(of: SpeechService.shared.transcript) { _, new in
            // 语音（按住空格或点麦克风）识别到的内容一律实时落到草稿里。
            if !new.isEmpty, SpeechService.shared.isRunning || reader.isVoiceCapturing {
                reader.aiDraft = new
            }
        }
    }

    private static let pillBottomGap: CGFloat = 9

    // MARK: Collapsed pill

    /// 录音中：宽度随文字增长（184 → 最多 420），字号和整体略微放大，
    /// 让用户一眼看出「正在听」。
    private var capturing: Bool { reader.isVoiceCapturing }
    private var liveText: String {
        let t = reader.aiDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? l10n.t("询问 Lumora，或就当前内容提问…") : t
    }
    private var pillWidth: CGFloat {
        guard capturing else { return 184 }
        let estimate = CGFloat(liveText.count) * 6.6 + 78
        return min(max(estimate, 200), 420)
    }

    private var pill: some View {
        HStack(spacing: 8) {
            Button {
                SpeechService.shared.toggle()
            } label: {
                Image(systemName: (SpeechService.shared.isRunning || capturing) ? "waveform" : "mic")
                    .font(.system(size: capturing ? 11 : 10))
                    .foregroundStyle((SpeechService.shared.isRunning || capturing) ? Color.red : .secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverTipOnce(l10n.t("实时语音识别"), id: "bottom.mic")

            Button {
                SpeechService.shared.stop()
                // 点搜索框：从**上次收缩的位置**展开。
                reader.reopenAiPanelAtPreferredPlace()
            } label: {
                HStack(spacing: 0) {
                    Text(liveText)
                        .font(.system(size: capturing ? 11.5 : 10, weight: capturing ? .medium : .regular))
                        .foregroundStyle(capturing ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverTipOnce(l10n.t("向 AI 提问（点击展开）") + " · " + l10n.t("Esc 键退出"), id: "bottom.ask")
        }
        .padding(.horizontal, capturing ? 13 : 11)
        .padding(.vertical, capturing ? 6 : 4)
        .frame(width: pillWidth)
        .scaleEffect(capturing ? 1.03 : 1, anchor: .bottom)
        .background {
            Capsule().fill(.ultraThinMaterial.opacity(0.55))
            Capsule().fill(Color.white.opacity(0.035))
        }
        .overlay {
            Capsule().strokeBorder(
                LinearGradient(colors: capturing
                               ? [Color.red.opacity(0.55), Color.red.opacity(0.12)]
                               : [.white.opacity(0.45), .white.opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: capturing ? 1.1 : 0.6)
        }
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.04), lineWidth: 0.4))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }

    // MARK: Expanded composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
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

            AiComposerField(text: composerBinding,
                            placeholder: l10n.t("输入问题；Shift+Enter 换行，按住空格可持续录音…"),
                            fontSize: 14,
                            minLines: 1,
                            maxLines: 6,
                            visibleLines: $visibleLines,
                            onSubmit: send,
                            onPasteImage: { data in reader.attachImage(data, label: l10n.t("粘贴的图片")) },
                            onPasteFiles: { urls in urls.forEach { reader.attachFile($0) } })
                .frame(height: Self.fieldHeight(lines: visibleLines))
                // 文字超过 6 行时，输入框右上角浮现「全屏」按钮（ChatGPT 网页版手感）。
                .overlay(alignment: .topTrailing) {
                    if visibleLines >= 6 {
                        Button { fullScreen = true } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 18, height: 18)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 5,
                                                                                      style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 1).padding(.trailing, 2)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        .hoverTipOnce(l10n.t("全屏编辑"), id: "bottom.fullscreen")
                    }
                }
                .animation(.easeOut(duration: 0.12), value: visibleLines)

            HStack(spacing: 12) {
                Button {
                    SpeechService.shared.toggle()
                    reader.isVoiceCapturing = SpeechService.shared.isRunning
                } label: {
                    Image(systemName: SpeechService.shared.isRunning ? "waveform" : "mic")
                        .font(.system(size: 14))
                        .foregroundStyle(SpeechService.shared.isRunning ? Color.red : .secondary)
                }
                .buttonStyle(.plain)
                .hoverTipOnce(l10n.t("实时语音识别"), id: "bottom.composer.mic")

                Button {
                    reader.attachImageFromClipboard()
                } label: {
                    Image(systemName: "paperclip")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .hoverTipOnce(l10n.t("添加图片或附件（也可直接粘贴 / 拖入）"), id: "bottom.attach")

                Button {
                    reader.reasoningMode = reader.reasoningMode.next
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: reader.reasoningMode.symbol)
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(reader.reasoningMode.label)
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(reader.reasoningMode == .alwaysOn
                                     ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .hoverTipOnce(l10n.t("思考模式：自动 / 深度 / 直答（点一下切换）"),
                              id: "bottom.reasoning")

                Spacer()

                if false {   // 全屏按钮已移到输入框右上角（见下方 overlay）
                    EmptyView()
                }

                Button {
                    reader.collapseAiPanelKeepingDraft()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .hoverTipOnce(l10n.t("收起（内容保留）"), id: "bottom.close")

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
        .sheet(isPresented: $fullScreen) {
            FullScreenComposer(onSend: {
                fullScreen = false
                send()
            }, onClose: { fullScreen = false })
            .frame(minWidth: 720, minHeight: 460)
        }
    }

    private var composerBinding: Binding<String> {
        Binding(get: { reader.aiDraft }, set: { reader.aiDraft = $0 })
    }

    private static func fieldHeight(lines: Int) -> CGFloat {
        let line = AiComposerField.lineHeight(fontSize: 14)
        return max(1, CGFloat(min(max(lines, 1), 6))) * line + 8
    }

    private var hasQuote: Bool { !reader.quotedInks.isEmpty }

    private var canSend: Bool {
        !reader.aiDraft.trimmingCharacters(in: .whitespaces).isEmpty || hasQuote
    }

    private func send() {
        let q = reader.aiDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotes = reader.quotedInks
        guard !q.isEmpty || !quotes.isEmpty else { return }
        SpeechService.shared.stop()
        reader.isVoiceCapturing = false
        reader.sendAiMessage(q, quotes: quotes)
        reader.aiDraft = ""
        reader.clearQuotes()
        reader.aiPanelMode = reader.aiPanelPreferredMode == .side ? .side : .bottom
    }
}

/// 6 行放不下时的全屏编辑：用同一个输入框组件，只是更高。
/// 与 ChatGPT 网页版的展开编辑一致。
struct FullScreenComposer: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @State private var lines = 6
    let onSend: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(l10n.t("编辑问题")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
            }
            AiComposerField(text: Binding(get: { reader.aiDraft }, set: { reader.aiDraft = $0 }),
                            placeholder: l10n.t("输入问题；Shift+Enter 换行"),
                            fontSize: 15,
                            minLines: 6,
                            maxLines: 18,
                            visibleLines: $lines,
                            onSubmit: onSend,
                            onPasteImage: { data in reader.attachImage(data, label: l10n.t("粘贴的图片")) },
                            onPasteFiles: { urls in urls.forEach { reader.attachFile($0) } })
                .frame(maxHeight: .infinity)
            HStack {
                Spacer()
                Button(action: onSend) {
                    Label(l10n.t("发送"), systemImage: "arrow.up")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
    }
}

/// Compact inline citation chip: small thumbnail + short label + remove.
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
                } else if ink.kind == .file {
                    Image(systemName: "paperclip")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 24)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else {
                    Image(systemName: "scribble.variable")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 24)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .buttonStyle(.plain)
            .help(l10n.t("查看引用内容"))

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
            } else if let text = ink.text, !text.isEmpty {
                ScrollView {
                    Text(text)
                        .font(.system(size: 11.5))
                        .textSelection(.enabled)
                        .frame(maxWidth: 420, alignment: .leading)
                }
                .frame(maxHeight: 260)
            } else {
                Text(l10n.t("预览生成中…"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            HStack {
                if ink.kind == .file, let url = ink.fileURL {
                    Button {
                        NSWorkspace.shared.open(url)
                        dismiss()
                    } label: {
                        Label(l10n.t("打开附件"), systemImage: "arrow.down.doc")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        reader.navigate(to: ink.pageNumber)
                        dismiss()
                    } label: {
                        Label(l10n.t("跳到该页"), systemImage: "arrow.right.doc")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                }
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
