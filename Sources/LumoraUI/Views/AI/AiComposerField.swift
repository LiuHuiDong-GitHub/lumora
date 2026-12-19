import SwiftUI
import LumoraCore
#if canImport(AppKit)
import AppKit
#endif

/// AI 问答输入框（ChatGPT 网页版手感）。
///
/// - `Enter` 发送，`Shift+Enter` 换行
/// - 高度随内容自适应，最多 `maxLines`（默认 6）行，之后内部滚动
/// - 滚动时 overlay 滚动条才出现，停下自动淡出
/// - 支持粘贴 / 拖入图片与文件（回调给上层变成引用附件）
public struct AiComposerField: NSViewRepresentable {
    @Binding private var text: String
    private let placeholder: String
    private let fontSize: CGFloat
    private let maxLines: Int
    private let minLines: Int
    private let onSubmit: () -> Void
    private let onPasteImage: ((Data) -> Void)?
    private let onPasteFiles: (([URL]) -> Void)?
    /// 当前实际占用的行数（1…maxLines），上层据此决定要不要显示「全屏」按钮。
    @Binding private var visibleLines: Int

    public init(text: Binding<String>,
                placeholder: String = "",
                fontSize: CGFloat = 14,
                minLines: Int = 1,
                maxLines: Int = 6,
                visibleLines: Binding<Int>,
                onSubmit: @escaping () -> Void,
                onPasteImage: ((Data) -> Void)? = nil,
                onPasteFiles: (([URL]) -> Void)? = nil) {
        self._text = text
        self.placeholder = placeholder
        self.fontSize = fontSize
        self.minLines = minLines
        self.maxLines = maxLines
        self._visibleLines = visibleLines
        self.onSubmit = onSubmit
        self.onPasteImage = onPasteImage
        self.onPasteFiles = onPasteFiles
    }

    /// 一行的高度（含行距），上层用它算 frame。
    public static func lineHeight(fontSize: CGFloat = 14) -> CGFloat {
        ceil(NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: fontSize)))
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        // overlay 滚动条 + 自动隐藏：滚动时浮现，停下淡出（ChatGPT 网页版一致）。
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .allowed

        let textView = ComposerTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: fontSize)
        textView.textContainerInset = NSSize(width: 0, height: 3)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.allowsUndo = true
        textView.placeholderString = placeholder
        textView.string = text
        textView.onSubmit = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onSubmit()
        }
        textView.onPasteImage = { [weak coordinator = context.coordinator] data in
            coordinator?.parent.onPasteImage?(data)
        }
        textView.onPasteFiles = { [weak coordinator = context.coordinator] urls in
            coordinator?.parent.onPasteFiles?(urls)
        }
        textView.registerForDraggedTypes([.fileURL, .tiff, .png])

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.scrollView = scrollView
        context.coordinator.observeScrolling()
        context.coordinator.reportLines()
        // 首次出现即聚焦：展开输入框后光标就在里面，不用再点一下。
        DispatchQueue.main.async {
            scrollView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? ComposerTextView else { return }
        if textView.string != text {
            let selected = textView.selectedRange()
            textView.string = text
            let limit = (text as NSString).length
            textView.setSelectedRange(NSRange(location: min(selected.location, limit), length: 0))
        }
        if textView.font?.pointSize != fontSize {
            textView.font = .systemFont(ofSize: fontSize)
        }
        textView.placeholderString = placeholder
        context.coordinator.reportLines()
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AiComposerField
        weak var textView: ComposerTextView?
        weak var scrollView: NSScrollView?
        private var scrollObserver: NSObjectProtocol?

        init(parent: AiComposerField) { self.parent = parent }

        deinit {
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        }

        func observeScrolling() {
            guard let scrollView else { return }
            scrollView.contentView.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak scrollView] _ in
                MainActor.assumeIsolated { scrollView?.flashScrollers() }
            }
        }

        /// 把「文字实际占了几行」报给 SwiftUI，用来决定输入框高度与全屏按钮。
        func reportLines() {
            guard let textView, let container = textView.textContainer,
                  let layout = textView.layoutManager else { return }
            layout.ensureLayout(for: container)
            let lineHeight = max(1, layout.defaultLineHeight(for: textView.font ?? .systemFont(ofSize: 14)))
            let used = layout.usedRect(for: container).height
            let raw = Int(ceil(used / lineHeight))
            let clamped = min(max(raw, parent.minLines), parent.maxLines)
            if parent.visibleLines != clamped {
                let value = clamped
                // 避免在布局阶段改状态触发 SwiftUI 警告。
                DispatchQueue.main.async { [weak self] in
                    self?.parent.visibleLines = value
                }
            }
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? ComposerTextView else { return }
            parent.text = textView.string
            textView.needsDisplay = true      // 重绘占位符
            reportLines()
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            (notification.object as? ComposerTextView)?.needsDisplay = true
        }
    }
}

/// 自定义 NSTextView：Enter 发送、Shift+Enter 换行、粘贴图片走回调、拖拽文件也收。
final class ComposerTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onPasteImage: ((Data) -> Void)?
    var onPasteFiles: (([URL]) -> Void)?
    var placeholderString: String = ""

    /// Enter → 发送；Shift+Enter / Option+Enter → 普通换行。
    override func doCommand(by selector: Selector) {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            onSubmit?()
            return
        }
        super.doCommand(by: selector)
    }

    override func keyDown(with event: NSEvent) {
        // keyCode 36 = Return，76 = 小键盘 Enter。
        if event.keyCode == 36 || event.keyCode == 76 {
            if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
                insertNewlineIgnoringFieldEditor(nil)
                return
            }
            onSubmit?()
            return
        }
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        if deliverPasteboardAttachments() { return }
        super.paste(sender)
    }

    /// 粘贴板里如果是图片 / 文件，转成引用附件而不是塞文字。
    private func deliverPasteboardAttachments() -> Bool {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty {
            onPasteFiles?(urls)
            return true
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pb.data(forType: type) {
                onPasteImage?(data)
                return true
            }
        }
        // 兜底：macOS 截图的剪贴板类型是 tiff 的各种变体（public.tiff /
        // Apple TIFF pasteboard type 等），显式类型检查会漏掉。
        // 只要能转成 NSImage 就当作图片附件收下。
        if let image = NSImage(pasteboard: pb),
           let tiff = image.tiffRepresentation {
            onPasteImage?(tiff)
            return true
        }
        return false
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        deliverDrag(sender, dryRun: true) ? .copy : super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if deliverDrag(sender, dryRun: false) { return true }
        return super.performDragOperation(sender)
    }

    private func deliverDrag(_ info: NSDraggingInfo, dryRun: Bool) -> Bool {
        let pb = info.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty {
            if !dryRun { onPasteFiles?(urls) }
            return true
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pb.data(forType: type) {
                if !dryRun { onPasteImage?(data) }
                return true
            }
        }
        return false
    }

    /// 占位符：空内容且未聚焦时显示。
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholderString.isEmpty, !isRichText else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 14),
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        let inset = textContainerInset
        let rect = NSRect(x: inset.width + 1, y: inset.height,
                          width: bounds.width - inset.width * 2,
                          height: max(0, bounds.height - inset.height * 2))
        placeholderString.draw(in: rect, withAttributes: attrs)
    }
}
