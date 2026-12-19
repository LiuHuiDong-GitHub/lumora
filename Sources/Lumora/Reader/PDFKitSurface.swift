import SwiftUI
import AppKit
import PDFKit
import LumoraCore
import LumoraUI

/// macOS PDF surface: continuous pages with Chrome-style gaps, fit-to-window,
/// pinch zoom, and **Ctrl + scroll wheel zoom** (missing in the previous build).
final class ZoomScrollPDFView: PDFView {
    /// Called when a PDF file is dropped onto the page surface.
    var onDropFile: ((URL) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    private func droppedPDFURL(_ sender: NSDraggingInfo) -> URL? {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first { $0.pathExtension.lowercased() == "pdf" }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedPDFURL(sender) != nil ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedPDFURL(sender) != nil ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let url = droppedPDFURL(sender) {
            onDropFile?(url)
            return true
        }
        return super.performDragOperation(sender)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            let delta = event.scrollingDeltaY
            var factor = 1.0
            if delta < 0 { factor = 0.9 }   // scroll down → zoom in
            else if delta > 0 { factor = 1.11 } // scroll up → zoom out
            let newScale = min(max(scaleFactor * factor, minScaleFactor), maxScaleFactor)
            scaleFactor = newScale
            return
        }
        super.scrollWheel(with: event)
    }
}

struct PDFKitSurface: NSViewRepresentable {
    let reader: ReaderState
    let bridge: PDFSurfaceBridge

    func makeNSView(context: Context) -> ZoomScrollPDFView {
        let pdfView = ZoomScrollPDFView(frame: .zero)
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        // We manage the scale explicitly so a freshly opened PDF always starts
        // at 100% instead of PDFKit's fit-to-width auto-scale.
        pdfView.autoScales = false
        pdfView.backgroundColor = surfaceColor(for: reader.theme, size: pdfView.bounds.size)
        if let doc = reader.displayDocument ?? reader.pdfService?.document {
            pdfView.document = doc
            context.coordinator.lastSetDocument = doc
            context.coordinator.lastSourceDocument = reader.pdfService?.document
            pdfView.scaleFactor = CGFloat(ReaderState.defaultZoomScale)
        }
        bridge.pdfView = pdfView
        bridge.setPageGaps(collapsed: reader.pageGapsCollapsed, animated: false)
        pdfView.onDropFile = { url in
            Task { @MainActor in reader.open(url: url) }
        }

        // Track scroll / zoom to (a) sync the readout without fighting the user,
        // and (b) bump the drawing layer's display tick.
        context.coordinator.pdfView = pdfView
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.didChangePage),
            name: .PDFViewPageChanged, object: pdfView)
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.didChangeScale),
            name: .PDFViewScaleChanged, object: pdfView)
        // Text selection → the ChatGPT-style quick action bar.
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.selectionChanged),
            name: .PDFViewSelectionChanged, object: pdfView)
        context.coordinator.observeScroll(of: pdfView)
        return pdfView
    }

    func updateNSView(_ pdfView: ZoomScrollPDFView, context: Context) {
        // Only (re)assign the document when the object identity truly changes.
        // Reassigning on every SwiftUI update triggers synchronous layout +
        // accessibility page-change notifications, which can recursively lock a
        // CoreGraphics lock and crash the app.
        let targetDoc = reader.displayDocument ?? reader.pdfService?.document
        if targetDoc !== context.coordinator.lastSetDocument {
            context.coordinator.lastSetDocument = targetDoc
            let isSourceChange = reader.pdfService?.document !== context.coordinator.lastSourceDocument
            context.coordinator.lastSourceDocument = reader.pdfService?.document
            if isSourceChange {
                // 真的打开了新文件：回到统一的默认缩放。
                pdfView.document = targetDoc
                pdfView.scaleFactor = CGFloat(ReaderState.defaultZoomScale)
            } else {
                // 同一份文件里虚拟页重排：**保留**缩放与阅读位置，
                // 否则每次重排都会跳回缩放 100%/150%，表现为「页面突然变大、跳页」。
                let scale = pdfView.scaleFactor
                bridge.preservingScroll {
                    pdfView.document = targetDoc
                }
                pdfView.scaleFactor = scale
            }
        }
        pdfView.backgroundColor = surfaceColor(for: reader.theme, size: pdfView.bounds.size)
        context.coordinator.observeScroll(of: pdfView)

        // Merge / restore page gaps when the user double-clicks a gap. PDFKit
        // re-lays out the pages, then the overlay is nudged so ink and virtual
        // pages follow the new geometry.
        if bridge.appliedGapCollapsed != reader.pageGapsCollapsed {
            // 用户双击页间隙切换了合并状态：锚定当前阅读位置地重排。
            bridge.setPageGaps(collapsed: reader.pageGapsCollapsed, animated: false)
            DispatchQueue.main.async {
                pdfView.layoutDocumentView()
                reader.bumpDisplay()
            }
        }

        // Perform the requested navigation only when the token changes —
        // ordinary state changes never re-jump the scroll position.
        if let nav = reader.navigation,
           context.coordinator.lastNavID != nav.id,
           let doc = pdfView.document {
            let display = nav.displayPage ?? reader.displayIndex(forPDFPage: nav.page)
            if display >= 0, display < doc.pageCount, let page = doc.page(at: display) {
                context.coordinator.lastNavID = nav.id
                let dest = PDFDestination(page: page,
                                          at: CGPoint(x: 0, y: page.bounds(for: .mediaBox).maxY))
                pdfView.go(to: dest)
                // Nudge the overlay so virtual pages re-position immediately.
                reader.bumpDisplay()
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(reader: reader, bridge: bridge) }

    // MARK: Coordinator

    @MainActor final class Coordinator: NSObject {
        let reader: ReaderState
        let bridge: PDFSurfaceBridge
        weak var pdfView: ZoomScrollPDFView?
        /// Last document object we assigned to `pdfView.document`; prevents
        // repeated re-assignment (which triggers accessibility/page-change
        // notifications and can recursively lock CoreGraphics).
        var lastSetDocument: PDFDocument?
        /// 上一次看到的**源**文档（`pdfService.document`），用来区分
        /// 「打开新文件」与「同文件里的虚拟页重排」。
        weak var lastSourceDocument: PDFDocument?
        var lastNavID: UUID?
        private var observingScroll = false
        /// 滚动/缩放通知按帧合并：一次惯性滚动会发出几百条 bounds 变化，
        /// 逐条 bump 会让 SwiftUI 把笔迹层整棵重建几百次。
        private lazy var tick = DisplayTickCoalescer { [weak self] in
            self?.reader.bumpDisplay()
        }
        init(reader: ReaderState, bridge: PDFSurfaceBridge) {
            self.reader = reader
            self.bridge = bridge
        }

        /// The clip view may not exist until a document is laid out, so we
        /// (re)attach the bounds-change observer whenever it becomes available.
        func observeScroll(of pdfView: ZoomScrollPDFView) {
            guard !observingScroll,
                  let clip = pdfView.documentView?.enclosingScrollView?.contentView else { return }
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(didScroll),
                name: NSView.boundsDidChangeNotification, object: clip)
            observingScroll = true
        }

        @objc func didChangePage() {
            // 合并 / 恢复页间隙时会重排并归位滚动，期间收到的翻页通知不是
            // 用户翻页——否则页码会被带跑，看起来像「跳到别的页」。
            guard !bridge.isAdjustingScroll else { return }
            guard let pdfView, let doc = pdfView.document,
                  let page = pdfView.currentPage else { return }
            reader.syncDisplayPage(doc.index(for: page))
        }

        @objc func didChangeScale() {
            guard let pdfView else { return }
            reader.updateZoomDisplay(pdfView.scaleFactor)
            // 虚拟页要跟着缩放进重排，但同样按帧合并。
            tick.request()
        }

        @objc func didScroll() {
            tick.request()
        }

        /// Publish the current text selection (page + text + rects) so the quick
        /// action bar can anchor itself right above the selected words.
        @objc func selectionChanged() {
            guard let pdfView else { return }
            guard let selection = pdfView.currentSelection,
                  let page = selection.pages.first,
                  let text = selection.string,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let doc = pdfView.document,
                  let pageNumber = reader.pdfPage(forDisplayIndex: doc.index(for: page)) else {
                reader.clearTextSelection()
                return
            }
            let rects = bridge.normalizedLineRects(of: selection, on: page)
            let anchor = bridge.overlayRect(selection.bounds(for: page), on: page)
            reader.setTextSelection(TextSelection(page: pageNumber, text: text,
                                                  anchor: anchor, normalizedRects: rects))
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}

// MARK: Theme → AppKit colour

private func surfaceColor(for theme: BackgroundTheme, size: CGSize) -> NSColor {
    switch theme {
    case .glass:
        // 图案色按整窗尺寸生成，窗口缩放时不会出现平铺接缝。
        let canvas = CGSize(width: max(size.width, 1800), height: max(size.height, 1400))
        return Lumora.pdfBackgroundColor(size: canvas)   // 浅灰蓝渐变（页面保持纯白）
    case .white:   return .white
    case .chrome:  return NSColor(srgbRed: 40/255, green: 40/255, blue: 40/255, alpha: 1)  // 暗灰 #282828
    }
}
