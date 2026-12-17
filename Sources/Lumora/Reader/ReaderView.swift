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
                case .ended:
                    scheduleSidebarHide()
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
            notePanelHost()
        }
    }

    /// 选中文字后紧跟出现的小条：Ask GPT（引用文本问 GPT）与 write notes
    /// （加一层浅色透明涂鸦并进入笔记）。
    @ViewBuilder private var selectionQuickActions: some View {
        if let selection = reader.textSelection, let anchor = selection.anchor,
           reader.notePanel == nil, reader.aiPanelMode == .collapsed {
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
            Button { study.open() } label: {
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
            // Esc always minimises the floating note panel — even while the
            // caret sits in its text editor.
            if event.type == .keyDown, event.keyCode == 53, reader.notePanel != nil {
                reader.requestCloseNotePanel()
                return nil
            }
            // Never swallow keys while the user is typing in a text field.
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                return event
            }
            if event.type == .keyDown {
                if event.keyCode == 53 {           // Esc
                    // Esc shrinks the AI panel back to the middle-bottom pill,
                    // for both the side rail and the middle-bottom panel.
                    if reader.aiPanelMode == .side || reader.aiPanelMode == .bottom {
                        reader.aiPanelMode = .collapsed
                        return nil
                    }
                    reader.exitTool()
                    return nil
                }
                if event.keyCode == 49,            // Space
                   reader.aiPanelMode != .collapsed,
                   !event.isARepeat {
                    if !SpeechService.shared.isRunning { SpeechService.shared.start() }
                    return nil
                }
            } else if event.type == .keyUp, event.keyCode == 49 {
                if SpeechService.shared.isRunning {
                    SpeechService.shared.stop()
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
