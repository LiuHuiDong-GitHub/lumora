import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import LumoraCore

#if canImport(AppKit)

// MARK: - 手稿画布纸张的平台扩展（米色/白色）

extension CanvasPaper {
    /// 纸张填充色。
    public var fillColor: NSColor {
        switch self {
        case .white:  return NSColor.white
        case .paper:  return NSColor(srgbRed: 250/255, green: 246/255, blue: 235/255, alpha: 1)   // #FAF6EB
        }
    }

    /// 笔迹颜色：白纸用系统暗色；米纸用稍深的墨色，便于对比。
    public var inkColor: NSColor {
        switch self {
        case .white:  return NSColor.labelColor
        case .paper:  return NSColor(srgbRed: 60/255, green: 54/255, blue: 48/255, alpha: 1)
        }
    }
}

/// 手稿画布：鼠标 / 触控板 / **iPad 边栏（Sidecar）+ Apple Pencil** 都能直接画，
/// 笔迹实时出现；压感会改变笔迹粗细。也接受连续互通的速绘底图，并支持
/// ⌘V 从通用剪贴板粘贴图像。
///
/// 用 AppKit 而不是 SwiftUI 手势的原因：只有 `NSEvent` 才拿得到平板事件的
/// 压感（`pressure`）与 `subtype == .tabletPoint`，SwiftUI 的 DragGesture 没有。
public struct InkCanvas: NSViewRepresentable {
    /// 底图（连续互通速绘），铺在笔迹下面，等比居中。
    public var backdrop: Data?
    /// 画布纸张：白色 / 米色（护眼）。用户可随时切换。
    public var paper: CanvasPaper
    /// 已保存的笔迹（页面归一化坐标，原点左上）。
    public var strokes: [[CGPoint]]
    /// 基础笔宽（压感会在此基础上放大）。
    public var lineWidth: CGFloat
    /// 一笔画完：回调归一化笔迹与平均压感。
    public var onCommit: ([[CGPoint]], CGFloat) -> Void
    /// 从剪贴板粘到图像（通用剪贴板 / 连续互通）。
    public var onImagePasted: (Data) -> Void

    public init(backdrop: Data?, paper: CanvasPaper = .paper,
                strokes: [[CGPoint]], lineWidth: CGFloat = 2,
                onCommit: @escaping ([[CGPoint]], CGFloat) -> Void,
                onImagePasted: @escaping (Data) -> Void) {
        self.backdrop = backdrop
        self.paper = paper
        self.strokes = strokes
        self.lineWidth = lineWidth
        self.onCommit = onCommit
        self.onImagePasted = onImagePasted
    }

    public func makeNSView(context: Context) -> InkCanvasNSView {
        let view = InkCanvasNSView()
        view.apply(backdrop: backdrop, paper: paper, strokes: strokes, lineWidth: lineWidth)
        view.onCommit = onCommit
        view.onImagePasted = onImagePasted
        return view
    }

    public func updateNSView(_ view: InkCanvasNSView, context: Context) {
        view.onCommit = onCommit
        view.onImagePasted = onImagePasted
        view.apply(backdrop: backdrop, paper: paper, strokes: strokes, lineWidth: lineWidth)
    }
}

/// 真正处理事件的视图：鼠标事件 + 平板（Apple Pencil over Sidecar）事件，
/// 并实现 `paste:` 接收图像。
public final class InkCanvasNSView: NSView, NSUserInterfaceValidations {
    var onCommit: (([[CGPoint]], CGFloat) -> Void)?
    var onImagePasted: ((Data) -> Void)?

    private var backdropImage: NSImage?
    private var committed: [[CGPoint]] = []
    private var live: [CGPoint] = []
    private var pressures: [CGFloat] = []
    private var baseLineWidth: CGFloat = 2
    private var paper: CanvasPaper = .paper
    private var needsRedraw = true

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, .tiff, .png])
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL, .tiff, .png])
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: 配置

    func apply(backdrop: Data?, paper: CanvasPaper, strokes: [[CGPoint]], lineWidth: CGFloat) {
        let image = backdrop.flatMap { NSImage(data: $0) }
        let backdropChanged = (image == nil) != (backdropImage == nil) || image !== backdropImage
        backdropImage = image
        self.paper = paper
        baseLineWidth = lineWidth
        if committed != strokes {
            committed = strokes
        }
        if backdropChanged || needsRedraw {
            needsRedraw = false
        }
        needsDisplay = true
    }

    // MARK: 绘制

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // 先铺纸张底色：白色 / 米色。笔迹与底图都画在这层之上。
        ctx.setFillColor(paper.fillColor.cgColor)
        ctx.fill(bounds)

        if let image = backdropImage, image.size.width > 0, image.size.height > 0 {
            let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
            let w = image.size.width * scale, h = image.size.height * scale
            let rect = CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                       respectFlipped: true, hints: nil)
        }

        ctx.setStrokeColor(paper.inkColor.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for stroke in committed { drawStroke(stroke, width: baseLineWidth, in: ctx) }
        if live.count > 1 {
            drawStroke(live, width: currentLiveWidth, in: ctx)
        }
    }

    private func drawStroke(_ stroke: [CGPoint], width: CGFloat, in ctx: CGContext) {
        guard stroke.count > 1 else { return }
        let path = CGMutablePath()
        path.move(to: point(stroke[0]))
        for p in stroke.dropFirst() { path.addLine(to: point(p)) }
        ctx.setLineWidth(width)
        ctx.addPath(path)
        ctx.strokePath()
    }

    private func point(_ normalized: CGPoint) -> CGPoint {
        CGPoint(x: normalized.x * bounds.width, y: normalized.y * bounds.height)
    }

    private var currentLiveWidth: CGFloat {
        guard let avg = averagePressure else { return baseLineWidth }
        return Self.width(base: baseLineWidth, pressure: avg)
    }

    private var averagePressure: CGFloat? {
        guard !pressures.isEmpty else { return nil }
        return pressures.reduce(0, +) / CGFloat(pressures.count)
    }

    static func width(base: CGFloat, pressure: CGFloat) -> CGFloat {
        // 0.5…2.0 倍基础笔宽：轻轻画细，用力画粗。
        let factor = 0.5 + 1.5 * max(0, min(1, pressure))
        return max(1, base * factor)
    }

    // MARK: 手写

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        live = [normalized(event)]
        pressures = [pressure(of: event)]
        needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        live.append(normalized(event))
        pressures.append(pressure(of: event))
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        live.append(normalized(event))
        pressures.append(pressure(of: event))
        let stroke = live
        let avg = averagePressure ?? 0.5
        live = []
        pressures = []
        if stroke.count > 1 {
            committed.append(stroke)
            needsDisplay = true
            onCommit?([stroke], avg)
        } else {
            needsDisplay = true
        }
    }

    private func normalized(_ event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        return CGPoint(x: min(max(local.x / bounds.width, 0), 1),
                       y: min(max(local.y / bounds.height, 0), 1))
    }

    /// Apple Pencil（Sidecar）走平板事件，`pressure` 有效；鼠标没有压感。
    private func pressure(of event: NSEvent) -> CGFloat {
        if event.subtype == .tabletPoint {
            return CGFloat(event.pressure)
        }
        return 0.5
    }

    // MARK: 粘贴图像（通用剪贴板 / 连续互通）

    @objc public func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        let types: [NSPasteboard.PasteboardType] = [
            .png, .tiff,
            NSPasteboard.PasteboardType("public.heic"),
            NSPasteboard.PasteboardType("public.jpeg")
        ]
        for type in types {
            if let data = pasteboard.data(forType: type), NSImage(data: data) != nil {
                onImagePasted?(data)
                return
            }
        }
        if let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation {
            onImagePasted?(tiff)
        }
    }

    // MARK: 拖放：隔空投送的速绘 / 截图直接拖进画布

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedImageData(sender) != nil ? .copy : super.draggingEntered(sender)
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let data = droppedImageData(sender) else { return false }
        onImagePasted?(data)
        return true
    }

    private func droppedImageData(_ sender: NSDraggingInfo) -> Data? {
        let pasteboard = sender.draggingPasteboard
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let imageURL = urls.first(where: { url in
               ["png", "jpg", "jpeg", "tiff", "tif", "heic", "pdf"]
                   .contains(url.pathExtension.lowercased())
           }),
           let data = try? Data(contentsOf: imageURL), NSImage(data: data) != nil {
            return data
        }
        return PencilDeviceMenu.imageData(from: pasteboard)
    }

    public func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) { return true }
        return false
    }
}

#endif
