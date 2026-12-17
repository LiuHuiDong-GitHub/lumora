import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

/// 带「滚动时显示、停下隐藏」滚动条的文本编辑区。
///
/// SwiftUI 的 `TextEditor` 在 macOS 上用的是自动隐藏滚动条，但长文本滚动时
/// 常常压根看不到进度条，用户不知道自己滚到哪了。这里换成 AppKit 的
/// `NSScrollView + NSTextView`，并显式设成 **overlay 滚动条 + 自动隐藏**：
/// 滚动过程中即时显现，停止滚动后自动淡出——正是想要的行为。
public struct ScrollableTextEditor: NSViewRepresentable {
    @Binding private var text: String
    private let fontSize: CGFloat
    private let insets: CGFloat

    public init(text: Binding<String>, fontSize: CGFloat = 14, insets: CGFloat = 12) {
        self._text = text
        self.fontSize = fontSize
        self.insets = insets
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        // 关键：overlay 滚动条 + 自动隐藏 —— 滚动时显示，停下淡出。
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .allowed

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: fontSize)
        textView.textContainerInset = NSSize(width: insets, height: insets)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.allowsUndo = true
        textView.string = text
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.scrollView = scrollView
        context.coordinator.observeScrolling()
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        // 只在下发内容与界面内容不一致时回写，避免打断用户输入的光标位置。
        if textView.string != text {
            let selected = textView.selectedRange()
            textView.string = text
            let limit = (text as NSString).length
            textView.setSelectedRange(NSRange(location: min(selected.location, limit), length: 0))
        }
        if textView.font?.pointSize != fontSize {
            textView.font = .systemFont(ofSize: fontSize)
        }
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ScrollableTextEditor
        weak var textView: NSTextView?
        weak var scrollView: NSScrollView?
        private var scrollObserver: NSObjectProtocol?

        init(parent: ScrollableTextEditor) { self.parent = parent }

        deinit {
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        }

        /// 滚动一开始就让 overlay 滚动条亮出来（AppKit 有自己的计时器负责淡出）。
        func observeScrolling() {
            guard let scrollView else { return }
            scrollView.contentView.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak scrollView] _ in
                MainActor.assumeIsolated {
                    scrollView?.flashScrollers()
                }
            }
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}
