import SwiftUI
import LumoraCore
import PhotosUI

/// The floating note panel: no “取消 / 保存 / 完成” buttons — anything you add
/// (text / ink / images) saves itself, together with the panel's size and
/// position, into the document's `.lumora` file. Drag the panel anywhere, resize
/// from any corner, and close it with Esc or a click outside: it shrinks with a
/// Dock-style genie animation back into the page's right-edge note marker.
public struct NotePanelView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared

    /// Reading area size — used to clamp move/resize and centre a fresh panel.
    let bounds: CGSize
    /// Where the genie animation lands on close (right-edge note marker).
    let genieTarget: CGPoint?
    /// Called once the minimise animation ends; the host then closes the panel.
    let onClosed: () -> Void
    /// Render-test hook: pretend the pointer rests on the handwriting canvas so
    /// the device button's appearance can be asserted without real hover events.
    let pretendHoveringCanvas: Bool

    public init(bounds: CGSize, genieTarget: CGPoint?, onClosed: @escaping () -> Void,
                pretendHoveringCanvas: Bool = false) {
        self.bounds = bounds
        self.genieTarget = genieTarget
        self.onClosed = onClosed
        self.pretendHoveringCanvas = pretendHoveringCanvas
    }

    // MARK: Panel state

    @State private var frame: NotePanelFrame = .default
    @State private var text = ""
    @State private var source: NoteSource = .keyboard
    @State private var images: [Data] = []
    @State private var savedStrokes: [[CGPoint]] = []
    @State private var currentStroke: [CGPoint] = []
    @State private var saveTask: Task<Void, Never>?
    @State private var selectedImageIndex = 0
    @State private var selectedImageItems: [PhotosPickerItem] = []
    /// 当天首次进入面板时显示一次「自动保存 / Esc 退出」占位提示。
    @State private var showFirstVisitHint = false
    /// 从 iPhone / iPad 连续互通速绘拿到的底图（铺在手稿最下面）。
    @State private var inkBackdrop: Data?
    /// 鼠标停在手稿区时才露出底部居中的「连接画笔设备」按钮。
    @State private var hoveringCanvas = false

    private var target: NotePanelTarget? { reader.notePanel }

    /// 页签存在 ReaderState 里，关掉再打开还停在同一页。
    private var mode: Binding<NotePanelMode> {
        Binding(get: { reader.notePanelMode },
                set: { reader.notePanelMode = $0 })
    }

    private var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !images.isEmpty || !savedStrokes.isEmpty || currentStroke.count > 1
    }

    public var body: some View {
        Group {
            if let target {
                panelBody(target)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.rect.midX, y: frame.rect.midY)
                    .scaleEffect(minimiseEffect.scale, anchor: minimiseEffect.anchor)
                    .offset(minimiseEffect.offset)
                    .opacity(minimiseEffect.opacity)
                    .animation(.easeInOut(duration: 0.28), value: reader.notePanelPhase)
                    .zIndex(100)
                    .allowsHitTesting(reader.notePanelPhase != .minimizing)
                    .onChange(of: reader.notePanelPhase) { _, phase in
                        switch phase {
                        case .open: flush()
                        case .minimizing:
                            flush()
                            onMinimiseFinished()
                        case .hidden: break
                        }
                    }
                    .onChange(of: text) { _, _ in scheduleSave() }
                    .onChange(of: images) { _, _ in flush() }
                    .onChange(of: reader.notePanel) { _, _ in
                        // Another page/annotation asked for the panel: save the
                        // current draft first, then load the new note.
                        flush()
                        loadNote()
                    }
                    .onAppear {
                        restoreFrame()
                        loadNote()
                        showFirstVisitHint = NotePanelHint.shouldShow()
                        if showFirstVisitHint { NotePanelHint.markShown() }
                    }
            }
        }
    }

    // MARK: Content

    @ViewBuilder private func panelBody(_ target: NotePanelTarget) -> some View {
        // 标题行（write notes · 第 N 页）整行移除：面板只有「分段选择器 + 内容」，
        // 内容的左右与底部与面板内边对齐，没有多余的行或提示条占位。
        VStack(spacing: 10) {
            // 悬停即切换：鼠标停在哪一项，内容层立刻切到那一项。
            CapsuleHoverPicker(items: NotePanelMode.allCases, selection: mode, hoverDelay: 0) { mode in
                l10n.t(mode.title)
            }

            Group {
                switch reader.notePanelMode {
                case .text: textEditor
                case .handwriting: handwritingCanvas
                case .images: imageGallery
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                // 当天首次进入时的轻提示（只出现一次，之后不再打扰）。
                if showFirstVisitHint && !hasContent && reader.notePanelMode == .text {
                    Text(l10n.t(NotePanelHint.placeholder))
                        .font(.system(size: 12)).foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(14)
        .background(panelBackground.allowsHitTesting(false))
        .overlay(panelBorder.allowsHitTesting(false))
        .overlay(alignment: .top) { dragHandle }
        // 移动 + 四角拉伸：一个交互函数入口，边框永不越出窗口。
        .notePanelInteraction(frame: $frame, bounds: bounds, onCommit: persistFrame)
    }

    /// 顶边拖拽把手：overlay 不占布局高度，只借用顶部留白那条 14pt 作为拖动区，
    /// 因此既能拖面板，又不会多出一整行标题。
    private var dragHandle: some View {
        ZStack {
            Capsule()
                .fill(Color.primary.opacity(0.16))
                .frame(width: 38, height: 4)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 14)
        .contentShape(Rectangle())
        .notePanelMoveHandle(frame: $frame, bounds: bounds, onCommit: persistFrame)
        .help(l10n.t("拖动移动面板"))
    }

    private var textEditor: some View {
        TextEditor(text: $text)
            .font(.system(size: 14))
            .scrollContentBackground(.hidden)
            .padding(12)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09)))
    }

    private var handwritingCanvas: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "applepencil.gen2").foregroundStyle(.secondary)
                Text(l10n.t("画布提示"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button(l10n.t("清空")) {
                    savedStrokes = []
                    currentStroke = []
                    inkBackdrop = nil
                    flush()
                }
                .buttonStyle(.plain).font(.system(size: 11))
            }
            GeometryReader { canvas in
                Canvas { context, size in
                    // 连续互通速绘铺在最下面，笔迹画在它之上。
                    if let data = inkBackdrop, let image = platformImage(data) {
                        context.draw(image, in: aspectFit(size: platformImageSize(data) ?? size,
                                                         in: size))
                    }
                    for stroke in savedStrokes + [currentStroke] where stroke.count > 1 {
                        var path = Path()
                        path.move(to: CGPoint(x: stroke[0].x * size.width, y: stroke[0].y * size.height))
                        for point in stroke.dropFirst() {
                            path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
                        }
                        context.stroke(path, with: .color(.primary), lineWidth: 2)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        currentStroke.append(CGPoint(x: value.location.x / max(canvas.size.width, 1),
                                                     y: value.location.y / max(canvas.size.height, 1)))
                    }
                    .onEnded { _ in
                        if currentStroke.count > 1 { savedStrokes.append(currentStroke) }
                        currentStroke = []
                        flush()
                    })
            }
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09)))
            // 悬停手稿时，底部居中露出「连接画笔设备」（与 macOS 图片编辑器一致）。
            .overlay(alignment: .bottom) {
                if hoveringCanvas || pretendHoveringCanvas {
                    PencilDeviceButton { data in
                        // 速绘到手 → 铺进手稿并立刻保存到 .lumora。
                        inkBackdrop = data
                        flush()
                    }
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .onHover { inside in
                withAnimation(.easeInOut(duration: 0.16)) { hoveringCanvas = inside }
            }
        }
    }

    /// 等比缩放铺满画布（速绘底图不拉伸变形）。
    private func aspectFit(size: CGSize, in canvas: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: canvas) }
        let scale = min(canvas.width / size.width, canvas.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h)
    }

    private var imageGallery: some View {
        HStack(spacing: 12) {
            if !images.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(Array(images.enumerated()), id: \.offset) { index, data in
                            if let platform = platformImage(data) {
                                Button { selectedImageIndex = index } label: {
                                    platform.resizable().scaledToFill()
                                        .frame(width: 62, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                        .overlay(RoundedRectangle(cornerRadius: 7)
                                            .strokeBorder(selectedImageIndex == index ? Color.accentColor : .clear, lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(width: 68)
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 14) {
                        ForEach(Array(images.enumerated()), id: \.offset) { index, data in
                            if let platform = platformImage(data) {
                                platform.resizable().scaledToFit()
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .id(index)
                            }
                        }
                        if images.isEmpty {
                            ContentUnavailableView(l10n.t("添加手稿图片"), systemImage: "photo.on.rectangle.angled",
                                                   description: Text(l10n.t("图库提示")))
                        }
                    }
                    .padding(10)
                }
                .onChange(of: selectedImageIndex) { _, index in
                    withAnimation(.easeInOut) { proxy.scrollTo(index, anchor: .center) }
                }
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09)))
            .overlay(alignment: .topTrailing) {
                PhotosPicker(selection: $selectedImageItems, maxSelectionCount: 30,
                             matching: .images, photoLibrary: .shared()) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 32)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .padding(10)
            }
        }
    }

    // MARK: Panel decorations

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(.regularMaterial)
    }

    private var panelBorder: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
    }

    // MARK: Persistence

    /// Restore the persisted size / position; a never-moved panel is centred.
    private func restoreFrame() {
        let stored = reader.notePanelFrame
        frame = stored == .default ? NotePanelFrame.centered(in: bounds)
                                   : stored.clamped(in: bounds)
    }

    /// Load the note behind this panel (blank when nothing saved yet).
    private func loadNote() {
        guard let target else { return }
        text = ""
        images = []
        savedStrokes = []
        currentStroke = []
        inkBackdrop = nil
        selectedImageIndex = 0
        guard let note = reader.noteDraft(for: target) else { return }
        text = note.content
        source = note.source
        images = note.imageDataBase64s.compactMap { Data(base64Encoded: $0) }
        savedStrokes = note.handwritingStrokes.map { stroke in
            stroke.points.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
        }
        inkBackdrop = note.handwritingBackdropBase64.flatMap { Data(base64Encoded: $0) }
        selectedImageIndex = images.isEmpty ? 0 : images.count - 1
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            flush()
        }
    }

    /// Auto-save the panel draft. Empty content is never written; an existing
    /// note that becomes empty is removed.
    private func flush() {
        guard let target else { return }
        let ink = currentStroke.count > 1 ? savedStrokes + [currentStroke] : savedStrokes
        let inkPoints = ink.map { pts -> Stroke in
            let width = Double(frame.width > 0 ? frame.width : 1)
            let height = Double(frame.height > 0 ? frame.height : 1)
            let points = pts.map { p in
                Point(x: Double(p.x) / width, y: Double(p.y) / height).clamped()
            }
            return Stroke(points: points, colorHex: "#202020", lineWidth: 2)
        }
        reader.upsertNotePanel(target: target,
                               content: text.isEmpty ? nil : text,
                               source: source,
                               imageBase64s: images.map { $0.base64EncodedString() },
                               strokes: inkPoints.isEmpty ? nil : inkPoints,
                               backdropBase64: inkBackdrop?.base64EncodedString())
    }

    private func persistFrame(_ f: NotePanelFrame) {
        frame = f
        reader.updateNotePanelFrame(f, bounds: bounds)
    }

    // MARK: Minimise (genie)

    private struct GenieEffect {
        var scale: CGFloat = 1
        var offset: CGSize = .zero
        var opacity: Double = 1
        var anchor: UnitPoint = .center
    }
    private var minimiseEffect: GenieEffect {
        if reader.notePanelPhase != .minimizing || genieTarget == nil {
            return GenieEffect()
        }
        let target = genieTarget!
        let center = CGPoint(x: frame.rect.midX, y: frame.rect.midY)
        return GenieEffect(scale: 0.06,
                           offset: CGSize(width: target.x - center.x,
                                          height: target.y - center.y),
                           opacity: 0,
                           anchor: .center)
    }

    /// Animation done → tell the host to drop the panel.
    private func onMinimiseFinished() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            reader.closeNotePanel()
            onClosed()
        }
    }
}

// MARK: - Helpers

#if canImport(AppKit)
private func platformImage(_ data: Data) -> SwiftUI.Image? {
    NSImage(data: data).map { SwiftUI.Image(nsImage: $0) }
}
private func platformImageSize(_ data: Data) -> CGSize? {
    NSImage(data: data)?.size
}
#else
private func platformImage(_ data: Data) -> SwiftUI.Image? {
    UIImage(data: data).map { SwiftUI.Image(uiImage: $0) }
}
private func platformImageSize(_ data: Data) -> CGSize? {
    UIImage(data: data)?.size
}
#endif
