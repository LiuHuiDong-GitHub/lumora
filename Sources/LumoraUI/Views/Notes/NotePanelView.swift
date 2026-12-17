import SwiftUI
import LumoraCore
import PhotosUI
#if canImport(AppKit)
import AppKit
#endif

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
    /// 手稿画布纸张：白色 / 米色（护眼），与笔迹一起保存。
    @AppStorage("Lumora.handwritingPaper") private var paperRaw = CanvasPaper.paper.rawValue
    private var paper: CanvasPaper { CanvasPaper(rawValue: paperRaw) ?? .paper }

    /// 从 iPhone / iPad 连续互通速绘拿到的底图（铺在手稿最下面）。
    @State private var inkBackdrop: Data?
    /// 「连接 iPad / iPhone 写稿」往返：稿纸送进系统「标记」，写完保存后收回来。
    /// 用共享实例，因为面板在「标记」期间会收起，回传不能依赖本视图还活着。
    @ObservedObject private var markup = MarkupRoundTrip.shared
    /// 手稿画布当前的点尺寸（渲染快照要用）。
    @State private var canvasSize: CGSize = .zero
    /// 鼠标停在手稿区时才露出底部居中的「连接画笔设备」按钮。
    @State private var hoveringCanvas = false
    /// 上一笔的平均压感（真机 iPad + Apple Pencil 才有）。
    @State private var lastPressure: CGFloat = 0.5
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
                    // 选完照片必须真的读进来 —— 之前漏了这一跳，所以「稿图」加不进图片。
                    .onChange(of: selectedImageItems) { _, items in
                        Task { await loadSelectedImages(items) }
                    }
                    .onChange(of: reader.notePanel) { _, _ in
                        // Another page/annotation asked for the panel: save the
                        // current draft first, then load the new note.
                        flush()
                        loadNote()
                    }
                    // 连续互通（iPhone / iPad）刚送来速绘：面板已经开着也要立刻铺上。
                    .onChange(of: reader.lastInkDeliveryAt) { _, _ in
                        if let data = reader.consumePendingInkBackdrop() {
                            inkBackdrop = data
                            flush()
                        }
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
        .padding(.top, 14)          // 左右与底部留白归零：内容贴着面板边缘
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
        // 换成 AppKit 文本视图：长文滚动时右侧即时出现进度条，停下自动隐藏。
        ScrollableTextEditor(text: $text, fontSize: 14, insets: 12)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09)))
    }

    private var handwritingCanvas: some View {
        VStack(spacing: 8) {
            // 「稿纸」在左，「清空 / 底色」在右，画笔入口固定在两者正中间，
            // 常驻显示（不再靠鼠标悬浮才出现）。
            HStack(spacing: 8) {
                Text(l10n.t("稿纸"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                markupButton
                Spacer(minLength: 4)
                Button(l10n.t("清空")) {
                    savedStrokes = []
                    currentStroke = []
                    inkBackdrop = nil
                    flush()
                }
                .buttonStyle(.plain).font(.system(size: 11))

                Button {
                    paperRaw = paper.next.rawValue
                    flush()
                } label: {
                    Image(systemName: paper == .white ? "doc.fill" : "doc.richtext")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help(l10n.t("切换画布底色：\(paper.title)"))
            }
            // 真实笔迹层：鼠标 / 触控板 / Sidecar Apple Pencil（带压感）都能画，
            // 速绘底图铺在笔迹下面，⌘V 可直接粘图。
            GeometryReader { geo in
                InkCanvas(backdrop: inkBackdrop, paper: paper,
                          strokes: savedStrokes.map { $0.map { CGPoint(x: $0.x, y: $0.y) } },
                          lineWidth: 2,
                          onCommit: { stroke, pressure in
                              savedStrokes.append(stroke[0])
                              lastPressure = pressure
                              flush()
                          },
                          onImagePasted: { data in
                              inkBackdrop = data
                              flush()
                          })
                .contentShape(Rectangle())
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09)))
                .onAppear { canvasSize = geo.size }
                .onChange(of: geo.size) { _, size in canvasSize = size }
            }
        }
    }

    // MARK: 手写往返（Markup）

    /// 底部主按钮：把**当前这张画布**（纸色 + 底图 + 已有笔迹）交给系统「标记」，
    /// 用户就能用 iPad / iPhone 接着写。
    private var markupButton: some View {
        Button(action: beginMarkupRoundTrip) {
            HStack(spacing: 6) {
                Image(systemName: "pencil.tip.crop.circle")
                    .font(.system(size: 11, weight: .semibold))
                Text(l10n.t("连接 iPad / iPhone 写稿"))
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.45)))
            .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(markup.isBusy)
        .help(l10n.t("把这张稿纸交给系统「标记」打开；iPad / iPhone 连上后用 Apple Pencil 接着写，写完保存会自动收回"))
    }

    private func beginMarkupRoundTrip() {
        guard canvasSize.width > 1, canvasSize.height > 1 else { return }
        guard let target else { return }
        let ink = currentStroke.count > 1 ? savedStrokes + [currentStroke] : savedStrokes
        guard let png = CanvasSnapshot.png(paper: paper, backdrop: inkBackdrop,
                                           strokes: ink, size: canvasSize) else { return }

        let reader = self.reader
        markup.start(png: png) { data in
            // 回来的图已经含纸张 + 底图 + 刚写的笔迹 → 直接存成新底图。
            // 此时面板是收起的，所以写模型而不是改视图状态。
            reader.applyHandwritingBackdrop(data, for: target)
        } onFailure: { message in
            NotePanelAlert.show(message: message, onOpenSettings: openAccessibilitySettings)
        }

        // 立刻把手稿面板收起来：用户不该同时看到 write notes 和「标记」里的图。
        reader.requestCloseNotePanel()
    }

    private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        if let url { NSWorkspace.shared.open(url) }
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
                            ContentUnavailableView(l10n.t("添加纸稿照片"), systemImage: "photo.on.rectangle.angled",
                                                   description: Text(l10n.t("按顺序添加的纸稿照片会显示在图库中")))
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
        // 连续互通刚送来的图像优先铺上（面板可能就是因为这个才打开的）。
        if let pending = reader.consumePendingInkBackdrop() {
            inkBackdrop = pending
            flush()
        }
        selectedImageIndex = images.isEmpty ? 0 : images.count - 1
    }

    /// 把 PhotosPicker 选中的照片读成 Data 追加进图库（并立刻落盘）。
    private func loadSelectedImages(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        var loaded: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                loaded.append(PencilDeviceMenu.pngData(from: data))
            }
        }
        await MainActor.run {
            guard !loaded.isEmpty else { return }
            images.append(contentsOf: loaded)
            selectedImageIndex = images.count - 1
            selectedImageItems = []
            flush()
        }
    }

    private func scheduleSave() {        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            flush()
        }
    }

    /// Auto-save the panel draft.
    private func flush() {
        guard let target else { return }
        let ink = currentStroke.count > 1 ? savedStrokes + [currentStroke] : savedStrokes
        // `InkCanvas` 回调的笔迹已经是画布内的归一化坐标（0…1），
        // 这里直接用，绝不能再除一次画布尺寸——那样会把笔迹缩到看不见。
        let inkPoints = ink.map { pts -> Stroke in
            Stroke(points: pts.map { Point(x: Double($0.x), y: Double($0.y)).clamped() },
                   colorHex: "#202020", lineWidth: 2)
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

// MARK: - Alerts

#if canImport(AppKit)
/// 面板在「标记」期间是收起的，所以失败提示走系统弹窗，保证用户一定能看到。
@MainActor
enum NotePanelAlert {
    static func show(message: String, onOpenSettings: (() -> Void)? = nil) {
        let alert = NSAlert()
        alert.messageText = "没能打开「标记」"
        alert.informativeText = message
        if let onOpenSettings, message.contains("辅助功能") {
            alert.addButton(withTitle: "去授权")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn { onOpenSettings() }
        } else {
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }
}
#endif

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
