import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LumoraCore
import LumoraUI

/// The reading area: top bar + sidebar + PDF surface + ink layer + floating
/// chrome. All floating chrome is centered over the reading area only.
struct ReaderView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var study = StudyGuideCenter.shared
    @State private var bridge = PDFSurfaceBridge()
    @State private var keyMonitor: Any?
    @State private var scrollMonitor: Any?
    @State private var sidebarShowTask: Task<Void, Never>?
    @State private var sidebarHideTask: Task<Void, Never>?
    @State private var pointerInRevealZone = false
    @State private var revealHintVisible = false
    @State private var revealHintTask: Task<Void, Never>?
    @State private var revealHintY: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                ReaderTopBar(leadingInset: 78)
                    .zIndex(1)

                HStack(spacing: 0) {
                    if reader.sidebarVisible {
                        SidebarView()
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        Divider()
                    }

                    ZStack {
                        canvasBackground

                        if reader.hasDocument {
                            PDFKitSurface(reader: reader, bridge: bridge)
                            DrawOverlayView(bridge: bridge)
                            chrome
                        } else {
                            WelcomeView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .animation(.snappy(duration: 0.22), value: reader.sidebarVisible)
            }
            .frame(minWidth: 900, minHeight: 640)
            .background(rootBackdrop.ignoresSafeArea())
            .ignoresSafeArea(.container, edges: .top)
            .overlay(dropHighlight)
            .overlay(alignment: .topLeading) { sidebarRevealHint(geo: geo) }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.pathExtension.lowercased() == "pdf" else { return }
                    Task { @MainActor in ReaderState.shared.open(url: url) }
                }
                return true
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    updateSidebarHover(x: point.x, y: point.y, width: geo.size.width)
                    // 语音提问期间：鼠标停在哪块，就悄悄把那块 OCR 成引用。
                    scheduleAttentionCapture(at: point, in: geo.size)
                case .ended:
                    scheduleSidebarHide()
                    attentionTask?.cancel()
                }
            }
            .onAppear { installKeyMonitor(); installScrollForwarder() }
            .onDisappear {
                removeKeyMonitor()
                removeScrollForwarder()
                sidebarShowTask?.cancel()
                sidebarHideTask?.cancel()
                revealHintTask?.cancel()
            }
        }
    }

    /// Where the genie animation flies to: the page's right-edge note marker, or
    /// the right edge of the reading area when that page isn't on screen.
    private func notePanelGenieAnchor(page: Int, in area: CGSize) -> CGPoint {
        if let rect = bridge.pageRect(page) {
            return CGPoint(x: rect.maxX - 32, y: rect.minY + 20)
        }
        return CGPoint(x: area.width - 34, y: area.height / 2)
    }

    /// Floating note panel + the click-outside-to-close catcher behind it.
    @ViewBuilder private func notePanelHost() -> some View {
        if reader.notePanel != nil {
            GeometryReader { area in
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { reader.requestCloseNotePanel() }
                    NotePanelView(bounds: area.size,
                                  genieTarget: notePanelGenieAnchor(
                                      page: reader.notePanel?.pageNumber ?? reader.currentPage,
                                      in: area.size),
                                  onClosed: {})
                }
            }
            .zIndex(50)
        }
    }

    @State private var isDropTargeted = false

    @ViewBuilder private var dropHighlight: some View {
        if isDropTargeted {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                    .padding(14)
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 34, weight: .semibold))
                    Text(l10n.t("松开以打开 PDF")).font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Color.accentColor)
                .padding(28)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    // MARK: Background (glass = frosted-glass layout)

    /// 毛玻璃版式的最底层：浅灰蓝渐变铺满整窗，侧栏与顶栏的毛玻璃层才有
    /// 颜色和明暗可以“糊”。其他主题仍是纯色画布。
    @ViewBuilder private var rootBackdrop: some View {
        if reader.theme == .glass {
            Lumora.GlassCanvas.backdrop
        } else {
            Lumora.canvas(reader.theme)
        }
    }

    /// 阅读区自身的底色：毛玻璃主题交给 PDFView 的渐变图案（页面纯白、
    /// 页面周围浅灰蓝），其他主题用实色。
    @ViewBuilder private var canvasBackground: some View {
        if reader.theme == .glass {
            Color.clear
        } else {
            Lumora.canvas(reader.theme).ignoresSafeArea()
        }
    }

    // MARK: Floating chrome

    private var chrome: some View {
        ZStack {
            // Page-gap double-click strips sit *below* the deck and all chrome so
            // they never steal taps from real content.
            PageGapToggleLayer(bridge: bridge)

            // Virtual study pages are rendered on top of their injected blank
            // pages (above the ink layer) so they are interactive and scroll with
            // the real PDF page flow — but *below* every floating tool, because
            // the deck is a full-height white sheet that would otherwise cover
            // the bottom-right tool palette on virtual pages.
            VirtualStudyLayer(bridge: bridge)

            MiniMapNoteMarkers(bridge: bridge)

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    ToolbarView()
                }
            }
            .padding(.trailing, 22)
            .padding(.bottom, 22)

            VStack {
                Spacer()
                BottomSearchBarView()   // manages its own bottom inset per mode
            }

            AiPanelView()

            if study.showBanner && !reader.onVirtualPage && reader.hasDocument
                && reader.currentPage <= study.firstChapterPage {
                studyBanner
            }

            selectionQuickActions
            bookmarkTags
            bookmarkPlacementLayer
            notePanelHost()
        }
    }

    // MARK: 书签（编辑 ▸ 加书签 → 光标变书签 → 点页面右侧放置）

    /// 放置模式：整页覆盖一层点击层，光标换成书签，点哪就在哪插书签。
    @ViewBuilder private var bookmarkPlacementLayer: some View {
        if reader.bookmarkPlacementMode {
            GeometryReader { area in
                Color.clear
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside {
                            NSCursor.imageCursor(symbol: "bookmark.fill").push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .gesture(SpatialTapGesture().onEnded { value in
                        if let hit = bridge.pageHit(at: value.location) {
                            reader.addBookmark(page: hit.page, anchorY: hit.normalized.y)
                        } else {
                            reader.cancelBookmarkPlacement()
                        }
                    })
                    .overlay(alignment: .top) {
                        Text(l10n.t("点击页面右侧任意位置添加书签 · Esc 取消"))
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Lumora.Palette.bookmark.opacity(0.4)))
                            .padding(.top, 10)
                            .allowsHitTesting(false)
                    }
            }
            .zIndex(70)
        }
    }

    /// 当前页右侧的书签小标签：点一下变成输入框，可写最多一行文字。
    @ViewBuilder private var bookmarkTags: some View {
        let tags = reader.bookmarks(onPage: reader.currentPage)
        if !tags.isEmpty {
            GeometryReader { _ in
                ForEach(tags) { tag in
                    // 只画当前真正可见的页上的书签；页滚出屏幕时标签跟着消失。
                    if let point = bridge.screenPoint(page: tag.pageNumber,
                                                      normalized: Point(x: 0.99,
                                                                        y: tag.anchorY ?? 0)) {
                        BookmarkTagView(tag: tag)
                            .position(x: point.x + 18, y: point.y)
                    }
                }
            }
            .allowsHitTesting(true)
        }
    }

    // MARK: 语音提问期间的注意力截图

    @State private var attentionTask: Task<Void, Never>?

    /// 鼠标在某处停留 0.45s 才截图，避免划过就抓一堆。
    private func scheduleAttentionCapture(at point: CGPoint, in size: CGSize) {
        guard reader.isVoiceCapturing, reader.hasDocument else { return }
        attentionTask?.cancel()
        attentionTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, reader.isVoiceCapturing else { return }
            guard let hit = bridge.pageHit(at: point) else { return }
            reader.captureAttentionRegion(page: hit.page, normalized: hit.normalized)
        }
    }

    /// 选中文字后紧跟出现的小条：Ask GPT（引用文本问 GPT）与 write notes
    /// （加一层浅色透明涂鸦并进入笔记）。
    @ViewBuilder private var selectionQuickActions: some View {
        if let selection = reader.textSelection, let anchor = selection.anchor,
           reader.notePanel == nil {
            GeometryReader { area in
                let barSize = CGSize(width: 176, height: 26)
                let above = anchor.minY - barSize.height - 8
                let y = above >= 8 ? above : min(anchor.maxY + 8, area.size.height - barSize.height - 8)
                let x = min(max(anchor.midX, barSize.width / 2 + 8),
                            area.size.width - barSize.width / 2 - 8)
                SelectionQuickActionsBar(
                    onAskGPT: {
                        reader.quoteTextSelection(page: selection.page,
                                                  text: selection.text,
                                                  rects: selection.normalizedRects)
                        bridge.clearVisualSelection()
                    },
                    onWriteNotes: {
                        reader.highlightTextSelection(page: selection.page,
                                                      text: selection.text,
                                                      rects: selection.normalizedRects)
                        bridge.clearVisualSelection()
                    }
                )
                .position(x: x, y: y + barSize.height / 2)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .zIndex(60)
        }
    }

    private var studyBanner: some View {
        VStack {
            Button {
                study.open()
                study.dismissBannerAfterDelay()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "graduationcap.fill")
                    Text(l10n.t("AI 导学"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(l10n.t("· 首章前 · 数学能力评估"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.35)))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.top, 12)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: Keyboard (Esc exits tool, hold Space talks)

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            let typing = (NSApp.keyWindow?.firstResponder as? NSTextView) != nil

            // ---- Esc：按「最贴近用户当前动作」的顺序逐层退出 ----
            if event.type == .keyDown, event.keyCode == 53 {
                // 1) 笔记浮层：关闭（笔迹保留在模型里，不会丢）。
                if reader.notePanel != nil {
                    reader.requestCloseNotePanel()
                    return nil
                }
                // 2) 笔迹气泡（Ask GPT｜write notes）：只收起气泡，
                //    笔迹保留，并退出笔迹工具回到阅读状态。
                if reader.dismissAnnotationBubble() { return nil }
                // 3) 有文字选择：取消选择（不退出工具、不动面板）。
                if reader.textSelection != nil {
                    reader.clearTextSelection()
                    bridge.clearVisualSelection()
                    return nil
                }
                // 4) AI 输入中：关闭并清空（文字 / 图片 / 引用）。
                if reader.aiPanelMode != .collapsed {
                    SpeechService.shared.stop()
                    reader.dismissAiComposerClearingDraft()
                    return nil
                }
                // 5) 书签光标：取消放置。
                if reader.bookmarkPlacementMode {
                    reader.cancelBookmarkPlacement()
                    return nil
                }
                // 6) 文本框里的 Esc 不抢（让 AppKit 自己处理）。
                if typing { return event }
                // 7) 否则退出当前笔迹工具。
                reader.exitTool()
                return nil
            }

            // ---- 空格：展开输入框 + 按住录音（正在打字时完全不拦）----
            if event.keyCode == 49, !typing {
                if event.type == .keyDown {
                    if !event.isARepeat {
                        reader.openAiComposer()
                        // 先记下起点：按住超过阈值才算录音，点一下只是展开输入框。
                        reader.spaceHoldTask?.cancel()
                        reader.spaceHoldTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(260))
                            guard !Task.isCancelled else { return }
                            reader.beginVoiceCapture()
                            if !SpeechService.shared.isRunning { SpeechService.shared.start() }
                            // 录音时把面板收成胶囊，识别文字实时显示在那里。
                            reader.aiPanelMode = .collapsed
                        }
                    }
                    return nil
                } else {
                    reader.spaceHoldTask?.cancel()
                    reader.spaceHoldTask = nil
                    if reader.isVoiceCapturing || SpeechService.shared.isRunning {
                        SpeechService.shared.stop()
                        reader.endVoiceCapture()
                        // 识别结果留在胶囊里，按 Enter 即可发送。
                        reader.aiPanelMode = .collapsed
                        return nil
                    }
                    return event
                }
            }

            // ---- Enter：胶囊收起状态下也能直接发送 ----
            if event.type == .keyDown, (event.keyCode == 36 || event.keyCode == 76), !typing {
                let hasDraft = !reader.aiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if hasDraft || !reader.quotedInks.isEmpty {
                    let text = reader.aiDraft
                    let quotes = reader.quotedInks
                    reader.sendAiMessage(text, quotes: quotes)
                    reader.aiDraft = ""
                    reader.clearQuotes()
                    reader.aiPanelMode = reader.aiPanelPreferredMode == .side ? .side : .bottom
                    return nil
                }
            }

            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Hovering a virtual question page should scroll the PDF like a real page.
    /// We forward those wheel events to the PDF's enclosing scroll view (calling
    /// `scrollWheel` on `PDFView` itself does nothing — the scroll happens in the
    /// internal `NSScrollView`), so the document moves with the wheel.
    private func installScrollForwarder() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard let pdfView = bridge.pdfView, let doc = pdfView.document else { return event }
            let p = pdfView.convert(event.locationInWindow, from: nil)
            guard pdfView.bounds.contains(p),
                  let page = pdfView.page(for: p, nearest: true) else { return event }
            let d = doc.index(for: page)
            guard let vp = reader.virtualPageIndex(forDisplayIndex: d) else { return event }
            let ids = reader.virtualPages[vp]
            let isQuestionPage = ids.allSatisfy { id in
                StudyGuideCenter.shared.doc?.cards.first { $0.id == id }?.kind == .question
            }
            guard isQuestionPage else { return event }
            let scrollView = pdfView.documentView?.enclosingScrollView ?? pdfView
            scrollView.scrollWheel(with: event)
            return nil
        }
    }

    private func removeScrollForwarder() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }

    /// Pointer is inside the *open* sidebar's real area (not just the edge strip).
    private func isOverSidebar(_ x: CGFloat) -> Bool {
        reader.sidebarVisible && x >= 0 && x <= Lumora.Metric.sidebarWidth + 8
    }

    /// A left-edge strip supports a dwell-to-open. While the pointer is over the
    /// sidebar itself nothing hides; once it leaves the sidebar area we hide it
    /// after a 1.5s grace period.
    private func updateSidebarHover(x: CGFloat, y: CGFloat, width: CGFloat) {
        let inRevealZone = x >= 0 && x <= width * 0.03

        if inRevealZone || isOverSidebar(x) {
            // Inside the sidebar zone → cancel any pending hide.
            sidebarHideTask?.cancel()
            sidebarHideTask = nil

            if inRevealZone && !reader.sidebarVisible {
                pointerInRevealZone = true
                revealHintY = y
                if !revealHintVisible, revealHintTask == nil {
                    revealHintTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(0.5))
                        guard !Task.isCancelled, pointerInRevealZone else { return }
                        withAnimation(.easeOut(duration: 0.12)) { revealHintVisible = true }
                    }
                }
                sidebarShowTask?.cancel()
                sidebarShowTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled, pointerInRevealZone else { return }
                    withAnimation(.snappy(duration: 0.22)) { reader.sidebarVisible = true }
                }
            } else {
                pointerInRevealZone = false
                sidebarShowTask?.cancel()
                hideRevealHint()
            }
        } else {
            // Slid out of the sidebar area → hide 1.5s later (if still open).
            pointerInRevealZone = false
            sidebarShowTask?.cancel()
            hideRevealHint()
            scheduleSidebarHide()
        }
    }

    private func hideRevealHint() {
        revealHintTask?.cancel()
        revealHintTask = nil
        if revealHintVisible { withAnimation(.easeOut(duration: 0.10)) { revealHintVisible = false } }
    }

    /// Hover hint shown beside the left-edge sidebar-reveal strip (0.5s dwell).
    @ViewBuilder private func sidebarRevealHint(geo: GeometryProxy) -> some View {
        if revealHintVisible, !reader.sidebarVisible, reader.hasDocument {
            Text(l10n.t("展开目录"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12)))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .allowsHitTesting(false)
                .offset(x: max(0, geo.size.width * 0.03) + 8,
                        y: min(max(8, revealHintY - 12), geo.size.height - 32))
                .transition(.opacity)
        }
    }

    /// Hide the sidebar 1.5s after the pointer leaves its area.
    private func scheduleSidebarHide() {
        guard reader.sidebarVisible else { return }
        sidebarHideTask?.cancel()
        sidebarHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy(duration: 0.22)) { reader.sidebarVisible = false }
        }
    }
}

// MARK: - Welcome / empty state

private struct WelcomeView: View {
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                // 标题与下方说明使用同一档浅色，避免纯黑标题抢视觉重心。
                Text("Lumora")
                    .font(.system(size: 24, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Text(l10n.t("PDF 书学习 AI 系统 · 阅读、标注、与 AI 对话"))
                    .font(Lumora.Typo.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            OpenPDFDropZone(l10n: l10n)
        }
    }
}

/// 整个虚线区域都是「打开 PDF」的命中区：点击弹出选择面板，也接受 PDF 拖入。
private struct OpenPDFDropZone: View {
    @ObservedObject var l10n: L10n
    @State private var hover = false

    private let zoneSize = CGSize(width: 400, height: 226)
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }

    var body: some View {
        Button {
            AppController.shared.openPDF()
        } label: {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(hover ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.06))
                        .frame(width: 56, height: 56)
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 27, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(hover ? Color.accentColor : Color.secondary)
                }
                .padding(.bottom, 2)

                Text(l10n.t("打开 PDF"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(hover ? Color.accentColor : Color.primary)

                Text(l10n.t("或把 PDF 文件拖到这里 · ⌘O"))
                    .font(Lumora.Typo.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(width: zoneSize.width, height: zoneSize.height)
            .background(shape.fill(hover ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.03)))
            .overlay(
                shape.strokeBorder(
                    hover ? Color.accentColor.opacity(0.95) : Color.primary.opacity(0.22),
                    style: StrokeStyle(lineWidth: 1.6, dash: [8, 6])
                )
            )
            .shadow(color: .black.opacity(hover ? 0.13 : 0.05),
                    radius: hover ? 18 : 9, y: hover ? 8 : 3)
            .scaleEffect(hover ? 1.012 : 1)
            .contentShape(shape)
        }
        .buttonStyle(DropZoneButtonStyle())
        .animation(.snappy(duration: 0.16), value: hover)
        .onHover { inside in
            guard inside != hover else { return }
            hover = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear { if hover { NSCursor.pop() } }
        .accessibilityLabel(Text(l10n.t("打开 PDF")))
        .accessibilityHint(Text(l10n.t("或把 PDF 文件拖到这里 · ⌘O")))
    }
}

/// Plain label + subtle press-in feedback (macOS `.plain` gives none).
private struct DropZoneButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.984 : 1)
            .opacity(configuration.isPressed ? 0.94 : 1)
            .animation(.linear(duration: 0.08), value: configuration.isPressed)
    }
}
