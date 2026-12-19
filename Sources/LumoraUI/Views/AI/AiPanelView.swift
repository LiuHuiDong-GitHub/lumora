import SwiftUI
import LumoraCore

/// ChatGPT-style AI answer panel.
/// - `.bottom`: springs up from the bottom with side/top margins.
/// - `.side`: docked to the right rail; the PDF stays centered behind it.
public struct AiPanelView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var composerLines = 1

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            ZStack {
                switch reader.aiPanelMode {
                case .bottom:
                    dismissCatcher
                    // Leaves a small gap to the top; taller than before (+18%).
                    panel(width: min(geo.size.width - 120, 760),
                          height: min(geo.size.height * 0.82 * 1.18, geo.size.height * 0.97),
                          cornerRadius: 22,
                          mode: .bottom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                case .side:
                    // Floating rail: PDF on the left stays bright, but a click on the
                    // empty area still collapses the panel (无需点右上角)。
                    ZStack(alignment: .trailing) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { reader.collapseAiPanelKeepingDraft() }
                        sideRail(in: geo)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                default:
                    EmptyView()
                }
            }
        }
        .ignoresSafeArea()
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: reader.aiPanelMode)
    }

    /// Invisible tap-catcher (no dimming) so the panel still reads as a floating
    /// card while an outside click collapses it.
    private var dismissCatcher: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { reader.collapseAiPanelKeepingDraft() }
    }

    // MARK: Side rail (floating rounded card, small gap to the app top)

    private func sideRail(in geo: GeometryProxy) -> some View {
        let width = min(400, geo.size.width * 0.42)
        let height = max(220, geo.size.height - 20)
        return panel(width: width, height: height, cornerRadius: 22, mode: .side)
            .padding(.top, 10)
            .padding(.trailing, 10)
            .padding(.bottom, 10)
            .frame(maxHeight: .infinity)
    }

    // MARK: Panel body (no top bar in any mode)

    private func panel(width: CGFloat, height: CGFloat,
                       cornerRadius: CGFloat, mode: AiPanelMode) -> some View {
        VStack(spacing: 0) {
            messageList
            Divider().opacity(0.5)
            composer
        }
        .frame(width: width, height: height)
        .background(chatSurface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 26, y: 8)
        .overlay(alignment: .topTrailing) { floatingControls(for: mode) }
    }

    /// Header bar removed — only a couple of floating glyph buttons remain.
    /// - middle (`.bottom`): ↖ arrow docks the panel to the right rail
    /// - right rail (`.side`): ↘ arrow brings it back
    /// The close (✕) button is intentionally gone; closing is done via Esc or
    /// clicking outside the panel.
    private func floatingControls(for mode: AiPanelMode) -> some View {
        HStack(spacing: 6) {
            // 顺序在两种位置下保持完全一致：历史 → 新建会话 → 换位置。
            historyButton
            newConversationButton
            if mode == .bottom {
                floatingButton("arrow.up.right", l10n.t("移到右侧"), id: "ai.dock") {
                    reader.aiPanelMode = .side
                }
            } else {
                floatingButton("arrow.down.left", l10n.t("移回中间"), id: "ai.undock") {
                    reader.aiPanelMode = .bottom
                }
            }
        }
        .padding(.top, 12)
        .padding(.trailing, 14)
    }

    /// Conversation history switcher: tap → open a popover listing earlier
    /// sessions so the user can always return to a previous chat.
    @ViewBuilder private var historyButton: some View {
        if !reader.conversations.isEmpty {
            Button { showHistory.toggle() } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(.ultraThinMaterial).opacity(0.9))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showHistory, arrowEdge: .top) {
                AiHistoryPopover(onClose: { showHistory = false })
            }
            .hoverTipOnce(l10n.t("聊天历史") + " · " + l10n.t("Esc 键退出"), id: "ai.history")
        }
    }

    private var newConversationButton: some View {
        floatingButton("plus.bubble", l10n.t("新建会话"), id: "ai.new") {
            reader.startNewConversation()
        }
    }

    /// Whether the history popover is open.
    @State private var showHistory = false
    /// 输入框实际占用行数（≥6 时在右上角浮现全屏按钮）。
    @State private var fullScreen = false

    private func floatingButton(_ symbol: String, _ help: String, id: String,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.ultraThinMaterial).opacity(0.9))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hoverTipOnce(help + " · " + l10n.t("Esc 键退出"), id: id)
    }

    /// ChatGPT-web-like surface: solid white (light) / near-black (dark).
    private var chatSurface: Color {
        colorScheme == .dark ? Color(red: 0.12, green: 0.12, blue: 0.13) : .white
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    let messages = reader.currentConversation()?.messages ?? []
                    if messages.isEmpty {
                        EmptyHint(symbol: "bubble.left.and.bubble.right", title: l10n.t("开始你的第一个提问"),
                                  subtitle: l10n.t("也可以从页面手写标注旁点击“Ask ChatGPT”"))
                    }
                    ForEach(messages) { msg in
                        MarkdownMessageRow(message: msg).id(msg.id)
                    }
                    // 底部锚点：新消息插入后立刻滚到它，而不是等下一次内容变化。
                    Color.clear.frame(height: 1).id(Self.bottomAnchorID)
                    if reader.isAiStreaming && reader.streamingMessageID == nil {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(l10n.t("正在思考…")).font(Lumora.Typo.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 26)      // clears the floating corner glyphs
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: reader.currentConversation()?.messages.count ?? 0) { _, _ in
                scrollToBottom(proxy)
            }
            // 发送瞬间就跳到底：用户按下发送的那一刻，视线应该已经在最新一条上。
            .onChange(of: reader.aiScrollRequest) { _, _ in
                scrollToBottom(proxy, animated: false)
            }
            .onChange(of: reader.currentConversation()?.messages.last?.content ?? "") { _, _ in
                if reader.isAiStreaming { scrollToBottom(proxy) }
            }
        }
    }

    /// 列表底部的固定锚点 id。
    private static let bottomAnchorID = "ai.bottom.anchor"

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard reader.currentConversation()?.messages.isEmpty == false else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.12)) {
                proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 引用条：让用户**看到被引用的到底是什么内容**，而不是只有一个页码。
            if !reader.quotedInks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(reader.quotedInks) { ink in
                            quoteChip(ink)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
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
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                }
                .buttonStyle(.plain)
                .hoverTipOnce(l10n.t("思考模式：自动 / 深度 / 直答（点一下切换）"),
                              id: "ai.reasoning")
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            HStack(alignment: .bottom, spacing: 8) {
                AiComposerField(text: Binding(get: { reader.aiDraft },
                                              set: { reader.aiDraft = $0 }),
                                placeholder: l10n.t("继续提问…（Shift+Enter 换行）"),
                                fontSize: 14, minLines: 1, maxLines: 6,
                                visibleLines: $composerLines,
                                onSubmit: send,
                                onPasteImage: { data in reader.attachImage(data, label: l10n.t("粘贴的图片")) },
                                onPasteFiles: { urls in urls.forEach { reader.attachFile($0) } })
                    .frame(height: max(22, CGFloat(min(max(composerLines, 1), 6))
                                       * AiComposerField.lineHeight(fontSize: 14) + 6))
                    .overlay(alignment: .topTrailing) {
                        if composerLines >= 6 {
                            Button { fullScreen = true } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 18, height: 18)
                                    .background(.ultraThinMaterial,
                                                in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 1).padding(.trailing, 2)
                            .transition(.opacity.combined(with: .scale(scale: 0.85)))
                            .hoverTipOnce(l10n.t("全屏编辑"), id: "ai.fullscreen")
                        }
                    }
                    .animation(.easeOut(duration: 0.12), value: composerLines)
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(canSend
                                    ? Color.accentColor : Color.secondary.opacity(0.4), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .hoverTipOnce(l10n.t("发送"), id: "ai.panel.send")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .sheet(isPresented: $fullScreen) {
            FullScreenComposer(onSend: {
                fullScreen = false
                send()
            }, onClose: { fullScreen = false })
            .frame(minWidth: 720, minHeight: 460)
        }
    }

    private var canSend: Bool {
        !reader.aiDraft.trimmingCharacters(in: .whitespaces).isEmpty || !reader.quotedInks.isEmpty
    }

    /// 引用小胶囊：缩略图 + 引用内容的开头（不是页码）。
    private func quoteChip(_ ink: QuotedInk) -> some View {
        HStack(spacing: 6) {
            if let image = ink.image {
                Image(platform: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 28, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Image(systemName: "text.quote")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 22)
            }
            Text(quotePreview(ink))
                .font(.system(size: 10.5))
                .lineLimit(1)
                .foregroundStyle(.primary)
            Button { reader.removeQuote(id: ink.id) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .help(ink.label)
    }

    private func quotePreview(_ ink: QuotedInk) -> String {
        let text = ink.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return ink.label }
        return String(text.replacingOccurrences(of: "\n", with: " ").prefix(48))
    }

    private func send() {
        let q = reader.aiDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotes = reader.quotedInks
        guard !q.isEmpty || !quotes.isEmpty else { return }
        // 关键修复：把引用一并送进 AI，之前这里丢了 quotes，
        // 所以「Ask GPT」只带了个页码，模型根本看不到选中的内容。
        reader.sendAiMessage(q, quotes: quotes)
        reader.clearQuotes()
        reader.aiDraft = ""
    }
}

/// Conversation-history popover shown from the history button. Lets the user
/// switch back to any earlier session or create a brand-new one.
struct AiHistoryPopover: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(l10n.t("对话历史")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button { reader.startNewConversation(); onClose() } label: {
                    Label(l10n.t("新建会话"), systemImage: "plus")
                        .font(.system(size: 11, weight: .regular))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            Divider()
            ScrollView {
                // History lists are short; a plain stack keeps every row alive
                // without lazy-loading surprises.
                VStack(spacing: 0) {
                    ForEach(Array(reader.conversations.reversed())) { conv in
                        AiHistoryRow(conversation: conv,
                                     isCurrent: conv.id == reader.currentConversationID,
                                     onSelect: {
                                         reader.selectConversation(conv.id)
                                         onClose()
                                     },
                                     onDelete: {
                                         reader.deleteConversation(conv.id)
                                         // Nothing left to show: dismiss the list.
                                         if reader.conversations.isEmpty { onClose() }
                                     })
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 300)
        }
        .frame(width: 260)
    }
}
