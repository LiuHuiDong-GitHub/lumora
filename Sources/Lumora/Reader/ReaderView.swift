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
            .sheet(item: Binding(
                get: { reader.notesPanelPage.map { NotePage(id: $0) } },
                set: { reader.notesPanelPage = $0?.id }
            )) { page in
                PageNotesSheet(page: page.id).environment(reader)
            }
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

    // MARK: Background (glass = real translucent material)

    @ViewBuilder private var canvasBackground: some View {
        if reader.theme == .glass {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
        } else {
            Lumora.canvas(reader.theme)
                .ignoresSafeArea()
        }
    }

    // MARK: Floating chrome

    private var chrome: some View {
        ZStack {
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

            // Virtual study pages are rendered on top of their injected blank
            // pages (above the ink layer) so they are interactive and scroll
            // with the real PDF page flow.
            VirtualStudyLayer(bridge: bridge)

            MiniMapNoteMarkers(bridge: bridge)

            if study.showBanner && !reader.onVirtualPage && reader.hasDocument
                && reader.currentPage <= study.firstChapterPage {
                studyBanner
            }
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
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(spacing: 20) {
            AppIconMark(size: 84)
                .shadow(color: .black.opacity(0.16), radius: 18, y: 8)

            VStack(spacing: 6) {
                Text("Lumora").font(.system(size: 26, weight: .semibold))
                Text(l10n.t("PDF 书学习 AI 系统 · 阅读、标注、与 AI 对话"))
                    .font(Lumora.Typo.body).foregroundStyle(.secondary)
                Text(l10n.t("可直接将 PDF 拖拽到此窗口打开"))
                    .font(Lumora.Typo.caption).foregroundStyle(.tertiary)
            }

            HStack(spacing: 12) {
                Button {
                    AppController.shared.openPDF()
                } label: {
                    Label(l10n.t("打开 PDF"), systemImage: "folder")
                        .font(Lumora.Typo.body.weight(.medium))
                        .padding(.horizontal, 18).padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    reader.loadSample()
                } label: {
                    Label(l10n.t("打开示例文档"), systemImage: "doc.text")
                        .font(Lumora.Typo.body.weight(.medium))
                        .padding(.horizontal, 18).padding(.vertical, 9)
                }
                .controlSize(.large)
            }
        }
        .padding(40)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
        .shadow(color: .black.opacity(0.10), radius: 30, y: 12)
    }
}
