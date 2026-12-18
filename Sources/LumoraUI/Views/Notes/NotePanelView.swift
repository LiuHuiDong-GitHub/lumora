import SwiftUI
import LumoraCore
import PhotosUI
import CryptoKit
#if canImport(AppKit)
import AppKit
#endif

/// 稿图照片：每张带一个稳定 id，配合 ImageDecodeCache 做缩略图 / 全图缓存。
///
/// id 用**内容签名**（SHA-256）而不是自增序号：同一张照片无论加几次、
/// 还是重开文档后重新载入，都得到同一个 id。这带来两个好处——
///   · 重复照片天然去重（添加前比一下签名即可）；
///   · 缩略图/大图缓存与磁盘缓存直接按内容命中，不再是「index-长度」这种
///     换个顺序就失效的 key。
struct GalleryPhoto: Identifiable, Equatable {
    let id: String
    var data: Data

    init(data: Data) {
        self.id = GalleryPhoto.signature(of: data)
        self.data = data
    }

    /// 保留给历史数据/测试用的显式 id 构造（id 仍按内容算，避免不同来源打架）。
    init(id: String, data: Data) {
        self.id = id
        self.data = data
    }

    static func signature(of data: Data) -> String {
        SHA256.hash(data: data).compactMap { String(format: "%02x", $0) }.joined()
    }
}

/// 拖拽排序的纯逻辑：把 `dragging` 挪到 `target` 的位置（目标在后方则放到其后）。
/// 抽成纯函数是为了能脱离 `DropInfo`（结构体，无法构造）直接测。
enum PhotoReorder {
    @discardableResult
    static func move(_ photos: inout [GalleryPhoto], dragging: String, onto target: String) -> Bool {
        guard dragging != target,
              let from = photos.firstIndex(where: { $0.id == dragging }),
              let to = photos.firstIndex(where: { $0.id == target }) else { return false }
        let item = photos.remove(at: from)
        photos.insert(item, at: to > from ? to : to)
        return true
    }
}

/// 拖拽排序代理：把拖过来的照片插到目标项的位置，位置真变了才落盘。
struct PhotoReorderDrop: DropDelegate {
    let itemID: String
    @Binding var photos: [GalleryPhoto]
    @Binding var draggedID: String?
    let onCommit: () -> Void

    func performDrop(info: DropInfo) -> Bool {
        guard let dragged = draggedID else { return false }
        var updated = photos
        withAnimation(.easeInOut(duration: 0.16)) {
            _ = PhotoReorder.move(&updated, dragging: dragged, onto: itemID)
        }
        guard updated.map(\.id) != photos.map(\.id) else { return false }
        photos = updated
        draggedID = nil
        onCommit()
        return true
    }
}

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
    @State private var photos: [GalleryPhoto] = []
    @State private var savedStrokes: [[CGPoint]] = []
    @State private var currentStroke: [CGPoint] = []
    @State private var saveTask: Task<Void, Never>?
    @State private var selectedPhotoID: String? = nil
    @State private var draggedPhotoID: String? = nil
    /// 显示区当前铺着的那张图（阶梯加载的产物）。
    @State private var stageImage: PlatformImage? = nil
    /// 显示区的缩放倍率与平移量（1 = 铺满，双击复位）。
    @State private var photoZoomScale: CGFloat = 1
    @State private var photoZoomOffset: CGSize = .zero
    @State private var selectedImageItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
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
            || !photos.isEmpty || !savedStrokes.isEmpty || currentStroke.count > 1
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
                    .onChange(of: photos) { _, _ in flush() }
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
        ScrollableTextEditor(text: $text, fontSize: 14, insets: 6)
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

    // MARK: 稿图（纸稿照片）

    private var imageGallery: some View {
        HStack(spacing: 8) {
            if !photos.isEmpty { photoRail }
            photoStage
        }
        // 中央虚线框和缩略图栏底部的小按钮共用这一个系统选图弹窗。
        .photosPicker(isPresented: $showPhotoPicker,
                      selection: $selectedImageItems,
                      maxSelectionCount: 30,
                      matching: .images,
                      photoLibrary: .shared())
    }

    /// 左侧缩略图栏：可拖拽排序；照片存在时，添加按钮落在栏内底部。
    private var photoRail: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(photos) { photo in
                    photoThumbnail(photo)
                }
                addPhotoButton(compact: true)
                    .padding(.top, 2)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
        }
        .frame(width: 76)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.09)))
    }

    private func photoThumbnail(_ photo: GalleryPhoto) -> some View {
        let isCurrent = photo.id == currentPhoto?.id
        return Group {
            if let thumb = ImageDecodeCache.shared.image(id: photo.id, data: photo.data, maxPixel: 160) {
                Image(platform: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Color.primary.opacity(0.06)
            }
        }
        .frame(width: 62, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(isCurrent ? Color.accentColor : Color.primary.opacity(0.10),
                          lineWidth: isCurrent ? 2 : 1))
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture { selectedPhotoID = photo.id }
        // 拖拽排序：拖到哪一张上就插到那一张前面。
        .onDrag {
            draggedPhotoID = photo.id
            return NSItemProvider(object: photo.id as NSString)
        }
        .onDrop(of: [.text], delegate: PhotoReorderDrop(itemID: photo.id,
                                                        photos: $photos,
                                                        draggedID: $draggedPhotoID,
                                                        onCommit: flush))
        .help(l10n.t("拖动可调整照片顺序"))
    }

    /// 右侧显示区：没照片时居中一个大虚线添加框；有照片时显示当前照片 + 右上角删除。
    ///
    /// 大图走「阶梯加载」：先铺已经缓存好的缩略图（切到这张照片的瞬间就有画面），
    /// 再后台解 1024 中图、最后补 1600 全图。好处是切照片/翻照片不会在
    /// 主线程上同步解一张几百万像素的图——那正是「点开照片卡一下」的来源。
    /// 照片**默认铺满整个显示区**，双指捏合放大/缩小、拖拽平移、双击复位。
    private var photoStage: some View {
        ZStack {
            if let photo = currentPhoto {
                if let shown = stageDisplayImage {
                    ZoomableImageView(image: shown,
                                      scale: $photoZoomScale,
                                      offset: $photoZoomOffset)
                        .overlay(alignment: .topTrailing) { trashButton }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                addPhotoButton(compact: false)
            }
        }
        .task(id: currentPhoto?.id) {
            // 换照片时把缩放/平移复位，否则会用上一张的倍率打开新图。
            photoZoomScale = 1
            photoZoomOffset = .zero
            if let photo = currentPhoto { await loadStages(photo) }
        }
        .onChange(of: photoZoomScale) { _, scale in
            // 放大到 1.8 倍以上时换更高清的一档，别让细节糊成一片。
            guard scale > 1.8, let photo = currentPhoto else { return }
            Task.detached(priority: .utility) {
                guard let hi = ImageDecodeCache.shared.image(id: photo.id, data: photo.data,
                                                            maxPixel: 2048) else { return }
                await MainActor.run { stageImage = hi }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.09)))
    }

    private var trashButton: some View {
        Button { deleteCurrentPhoto() } label: {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Color(red: 1.0, green: 0.37, blue: 0.34), in: Circle())
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
        }
        .buttonStyle(.plain)
        .padding(8)
        .help(l10n.t("删除这张纸稿照片"))
    }

    /// 显示区这一帧该铺哪张图：优先用缓存里**已经解好**的最高一档，
    /// 一档都没有时才退回 160px 缩略图（解码极快，不会卡主线程）。
    private var stageDisplayImage: PlatformImage? {
        guard let photo = currentPhoto else { return nil }
        if let stageImage { return stageImage }
        for pixel in [1600, 1024] {
            if let ready = ImageDecodeCache.shared.cached(id: photo.id, maxPixel: pixel) { return ready }
        }
        return ImageDecodeCache.shared.image(id: photo.id, data: photo.data, maxPixel: 160)
    }

    /// 阶梯加载：160（缓存命中）→ 1024 → 1600，解码全在后台线程。
    private func loadStages(_ photo: GalleryPhoto) async {
        stageImage = nil
        if let thumb = ImageDecodeCache.shared.cached(id: photo.id, maxPixel: 160)
            ?? ImageDecodeCache.shared.image(id: photo.id, data: photo.data, maxPixel: 160) {
            stageImage = thumb
        }

        let mid = await Task.detached(priority: .userInitiated) {
            ImageDecodeCache.shared.image(id: photo.id, data: photo.data, maxPixel: 1024)
        }.value
        guard !Task.isCancelled else { return }
        if let mid { stageImage = mid }

        let full = await Task.detached(priority: .utility) {
            ImageDecodeCache.shared.image(id: photo.id, data: photo.data, maxPixel: 1600)
        }.value
        guard !Task.isCancelled else { return }
        if let full { stageImage = full }
    }

    /// 添加入口：未添加时是显示区中央的虚线大框，已有照片时是缩略图栏底部的小按钮。
    private func addPhotoButton(compact: Bool) -> some View {
        Button { showPhotoPicker = true } label: {
            if compact {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 34)
                    .background(Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.22),
                                      style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Color.primary.opacity(0.55))
                    Text(l10n.t("添加纸稿照片"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.75))
                    Text(l10n.t("按顺序添加的纸稿照片会显示在图库中"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.primary.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(18)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.42),
                                      style: StrokeStyle(lineWidth: 1.6, dash: [7, 5]))
                        .padding(10)
                )
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .help(l10n.t("添加纸稿照片"))
    }

    private var currentPhoto: GalleryPhoto? {
        photos.first { $0.id == selectedPhotoID } ?? photos.first
    }

    private func deleteCurrentPhoto() {
        guard let photo = currentPhoto else { return }
        ImageDecodeCache.shared.forget(id: photo.id)
        stageImage = nil
        let index = photos.firstIndex { $0.id == photo.id }
        photos.removeAll { $0.id == photo.id }
        if let index, !photos.isEmpty {
            selectedPhotoID = photos[min(index, photos.count - 1)].id
        } else {
            selectedPhotoID = nil
        }
        flush()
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
        photos = []
        savedStrokes = []
        currentStroke = []
        inkBackdrop = nil
        selectedPhotoID = nil
        guard let note = reader.noteDraft(for: target) else { return }
        text = note.content
        source = note.source
        var seenSignatures = Set<String>()
        photos = note.imageDataBase64s.compactMap { base64 in
            guard let data = Data(base64Encoded: base64) else { return nil }
            let photo = GalleryPhoto(data: data)
            // 旧版本可能存进过重复照片：载入时按内容签名去重。
            guard seenSignatures.insert(photo.id).inserted else { return nil }
            return photo
        }
        selectedPhotoID = photos.isEmpty ? nil : photos[photos.count - 1].id
        if !photos.isEmpty {
            let warm = photos.map { (id: $0.id, data: $0.data) }
            Task.detached(priority: .utility) { PhotoImport.prewarmThumbnails(warm) }
        }
    }

    /// 把 PhotosPicker 选中的照片读进来并追加进图库。
    ///
    /// 解码 + 降采样 + JPEG 编码全部丢到后台任务，主线程只做数组拼接，
    /// 所以「选完照片立刻有反馈、界面不卡」；缩略图随后在后台预热，
    /// 之后滚动列表不会再一次次现解。
    private func loadSelectedImages(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        var loaded: [Data] = []
        for item in items {
            guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
            let normalized = await Task.detached(priority: .userInitiated) {
                PhotoImport.normalize(raw)
            }.value
            loaded.append(normalized)
        }
        guard !loaded.isEmpty else { return }

        // 同一张照片加第二次直接忽略：id 是内容签名，比对即可。
        var seen = Set(photos.map(\.id))
        var added: [GalleryPhoto] = []
        for data in loaded {
            let photo = GalleryPhoto(data: data)
            guard seen.insert(photo.id).inserted else { continue }
            added.append(photo)
        }
        guard !added.isEmpty else {
            selectedImageItems = []
            return
        }
        photos.append(contentsOf: added)
        selectedPhotoID = photos[photos.count - 1].id
        selectedImageItems = []
        flush()

        let warm = added.map { (id: $0.id, data: $0.data) }
        Task.detached(priority: .utility) {
            PhotoImport.prewarmThumbnails(warm)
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
                               imageBase64s: photos.map { $0.data.base64EncodedString() },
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
