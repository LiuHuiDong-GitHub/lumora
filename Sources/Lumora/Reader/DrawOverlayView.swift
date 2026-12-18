import SwiftUI
import LumoraCore
import LumoraUI

/// Transparent drawing canvas sitting exactly over the PDF surface.
/// Strokes are stored page-normalized so they stay on their page across
/// scroll/zoom. Draw / erase gestures are only captured when the tool is on.
///
/// The text tool lets the user click anywhere on a page to place a text box,
/// then type into it. Text boxes are anchored page-normalized just like ink,
/// so they travel with the page across scroll and zoom.
struct DrawOverlayView: View {
    @Environment(ReaderState.self) private var reader
    let bridge: PDFSurfaceBridge

    @State private var currentPoints: [CGPoint] = []
    @State private var redrawTick = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Canvas { context, size in
                    _ = redrawTick   // recompute when the surface scrolls / zooms
                    for page in bridge.visiblePages() {
                        guard let rect = bridge.pageRect(page) else { continue }
                        for ann in reader.annotations(onPage: page) {
                            if ann.kind == .highlight {
                                drawHighlight(context, ann, in: rect)
                                continue
                            }
                            if ann.kind == .text {
                                // The box under edit is shown by the inline
                                // editor instead, so it isn't drawn twice.
                                if ann.id != reader.editingTextAnnotationID {
                                    drawText(context, ann, in: rect)
                                }
                                continue
                            }
                            for (index, stroke) in ann.strokes.enumerated() {
                                drawStroke(context, stroke,
                                           annotationID: ann.id, index: index, in: rect)
                            }
                        }
                    }
                    if currentPoints.count > 1 {
                        var path = Path()
                        path.move(to: currentPoints[0])
                        for p in currentPoints.dropFirst() { path.addLine(to: p) }
                        context.stroke(path, with: .color(Color(hex: reader.drawColorHex)),
                                       lineWidth: CGFloat(reader.drawLineWidth))
                    }
                }
                .allowsHitTesting(reader.activeTool == .draw)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard reader.activeTool == .draw else { return }
                            currentPoints.append(value.location)
                        }
                        .onEnded { value in
                            guard reader.activeTool == .draw else { return }
                            currentPoints.append(value.location)
                            commitStroke(points: currentPoints, first: currentPoints.first!)
                            currentPoints = []
                        }
                )

                // Tap layer for the text tool: place a new text box or start
                // editing an existing one at the tapped page position.
                Color.clear
                    .contentShape(Rectangle())
                    .allowsHitTesting(reader.activeTool == .text)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { value in
                                guard reader.activeTool == .text else { return }
                                handleTextTap(at: value.location)
                            }
                    )

                // Inline editor for the text box currently being edited.
                TextAnnotationEditor(bridge: bridge)

                EraserTapForwarder(reader: reader, bridge: bridge)
                    .allowsHitTesting(reader.activeTool == .eraser)
            }
        }
        .onChange(of: reader.displayTick) { _, _ in redrawTick &+= 1 }
        .overlay(alignment: .topLeading) { bubbles }
    }

    /// 选文涂鸦的浅色透明底（压在文字上也不影响阅读）。
    private static let highlightColor = Color(red: 1.0, green: 0.86, blue: 0.20).opacity(0.22)

    // MARK: Rendering

    /// 笔迹绘制：路径按「注解 + 笔迹序号」缓存（归一化 0…1 空间），
    /// 每帧只做一次仿射变换。滚动时 CPU 不再逐点重建路径，只把缓存的
    /// Path 交给 GPU 变换——这是翻页/缩放不掉帧的关键一笔。
    private func drawStroke(_ context: GraphicsContext, _ stroke: Stroke,
                            annotationID: String, index: Int, in rect: CGRect) {
        guard stroke.points.count > 1, rect.width > 1, rect.height > 1 else { return }
        let path = AnnotationPathCache.shared.path(for: stroke,
                                                   key: "\(annotationID)-\(index)")
        let scale = max(rect.width, rect.height)
        context.drawLayer { layer in
            layer.transform = CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(x: rect.width, y: rect.height)
            // 线宽写的是绝对大小，除以页面缩放才能保持视觉粗细不变。
            layer.stroke(path, with: .color(Color(hex: stroke.colorHex)),
                         lineWidth: CGFloat(stroke.lineWidth) / scale)
        }
    }

    /// 选文涂鸦：浅色透明高亮，压在文字上仍能看清原文。
    private func drawHighlight(_ context: GraphicsContext, _ ann: Annotation, in rect: CGRect) {
        for r in ann.highlightRects ?? [] {
            let box = CGRect(x: rect.minX + CGFloat(r.x) * rect.width,
                             y: rect.minY + CGFloat(r.y) * rect.height,
                             width: CGFloat(r.width) * rect.width,
                             height: CGFloat(r.height) * rect.height)
            guard box.width > 0.5, box.height > 0.5 else { continue }
            let path = Path(roundedRect: box.insetBy(dx: -0.5, dy: -0.5), cornerRadius: 2)
            context.fill(path, with: .color(Self.highlightColor))
        }
    }

    private func drawText(_ context: GraphicsContext, _ ann: Annotation, in rect: CGRect) {
        guard let text = ann.text, !text.isEmpty else { return }
        let pt = CGPoint(
            x: rect.minX + CGFloat(ann.anchor.x) * rect.width,
            y: rect.minY + CGFloat(ann.anchor.y) * rect.height
        )
        context.draw(
            Text(text)
                .font(.system(size: CGFloat(ann.textSize ?? reader.textSize), weight: .regular))
                .foregroundStyle(Color(hex: ann.textColorHex ?? reader.textColorHex)),
            at: pt,
            anchor: .topLeading
        )
    }

    // MARK: Ink commit

    private func commitStroke(points: [CGPoint], first: CGPoint) {
        guard points.count > 1 else { return }
        let page: Int, anchor: Point
        if let hit = bridge.pageHit(at: first) {
            page = hit.page
            anchor = hit.normalized
        } else {
            page = reader.currentPage
            anchor = Point(x: 0.5, y: 0.5)
        }
        let rect = bridge.pageRect(page) ?? .zero
        var normPoints: [Point] = []
        for p in points {
            let nx = (p.x - rect.minX) / max(rect.width, 1)
            let ny = (p.y - rect.minY) / max(rect.height, 1)
            normPoints.append(Point(x: Double(nx), y: Double(ny)).clamped())
        }
        let stroke = Stroke(points: normPoints,
                            colorHex: reader.drawColorHex,
                            lineWidth: reader.drawLineWidth)
        let ann = Annotation(pageNumber: page, kind: .ink, strokes: [stroke],
                             anchor: anchor,
                             createdAt: ISO8601DateFormatter().string(from: Date()))
        reader.addAnnotation(ann)
    }

    // MARK: Text tool placement / editing

    private func handleTextTap(at location: CGPoint) {
        guard let hit = bridge.pageHit(at: location) else { return }

        // Drop any empty text box left behind before starting a new one.
        if let prev = reader.editingTextAnnotationID {
            reader.deleteTextAnnotationIfEmpty(id: prev)
        }

        // If a text box already exists near the tapped page point, edit it.
        if let existing = reader.textAnnotations(onPage: hit.page).first(where: { ann in
            let dx = ann.anchor.x - hit.normalized.x
            let dy = ann.anchor.y - hit.normalized.y
            return hypot(dx, dy) < 0.06
        }) {
            reader.selectedAnnotationID = nil
            reader.editingTextAnnotationID = existing.id
            return
        }

        // Otherwise drop a new text box at the tapped position and edit it.
        _ = reader.addTextAnnotation(page: hit.page, anchor: hit.normalized)
    }

    // MARK: Bubbles

    @ViewBuilder private var bubbles: some View {
        if let id = reader.selectedAnnotationID,
           let ann = reader.annotations.first(where: { $0.id == id }),
           ann.kind == .ink,
           ann.pageNumber == reader.currentPage,
           let pt = bridge.screenPoint(page: ann.pageNumber, normalized: ann.anchor) {
            AnnotationBubbleView(annotation: ann) {
                reader.openNotePanel(annotationID: ann.id, page: ann.pageNumber)
            }
            .position(x: pt.x + 62, y: pt.y - 28)
        }
    }
}

/// Inline editor for the text annotation currently being edited.
/// Repositions itself on every display tick so it stays glued to its page
/// while the PDF scrolls / zooms.
private struct TextAnnotationEditor: View {
    let bridge: PDFSurfaceBridge
    @Environment(ReaderState.self) private var reader
    @FocusState private var focused: Bool
    @State private var reposition = 0

    var body: some View {
        let id = reader.editingTextAnnotationID

        Group {
            if let id,
               let ann = reader.annotations.first(where: { $0.id == id }),
               let pt = bridge.screenPoint(page: ann.pageNumber, normalized: ann.anchor) {
                ZStack {
                    TextField("输入文字", text: Binding(
                        get: { reader.annotations.first(where: { $0.id == id })?.text ?? "" },
                        set: { reader.updateTextAnnotation(id: id, text: $0) }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: CGFloat(ann.textSize ?? reader.textSize)))
                    .foregroundStyle(Color(hex: ann.textColorHex ?? reader.textColorHex))
                    .focused($focused)
                    .onExitCommand { reader.editingTextAnnotationID = nil }
                    .onAppear { focused = true }
                }
                .frame(width: 220)
                // Reposition on every scroll/zoom tick so the box stays glued
                // to its page while the PDF moves underneath.
                .position(x: pt.x + 115 + CGFloat(reposition) * 0,
                          y: pt.y + 16)
                .onChange(of: reader.displayTick) { _, _ in reposition += 1 }
                .onChange(of: reader.editingTextAnnotationID) { _, newValue in
                    if newValue != nil { focused = true }
                }
                .onAppear { focused = true }
            }
        }
    }
}

/// Eraser capture layer: taps a stroke to delete its annotation; taps a text
/// box near the tap point to delete the text annotation.
private struct EraserTapForwarder: View {
    let reader: ReaderState
    let bridge: PDFSurfaceBridge

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        guard reader.activeTool == .eraser else { return }

                        if let hit = bridge.pageHit(at: value.location),
                           let ann = reader.annotations(onPage: hit.page).first(where: { ann in
                               ann.strokes.contains { stroke in
                                   stroke.points.contains { norm in
                                       hypot(norm.x - hit.normalized.x, norm.y - hit.normalized.y) < 0.035
                                   }
                               }
                           }) {
                            reader.deleteAnnotation(ann.id)
                            return
                        }

                        // Erasing a text box: delete any text box near the tap.
                        if let hit = bridge.pageHit(at: value.location) {
                            let textBox = reader.textAnnotations(onPage: hit.page).first { ann in
                                let dx = ann.anchor.x - hit.normalized.x
                                let dy = ann.anchor.y - hit.normalized.y
                                return hypot(dx, dy) < 0.06
                            }
                            if let textBox {
                                reader.deleteAnnotation(textBox.id)
                            }
                        }
                    }
            )
    }
}
