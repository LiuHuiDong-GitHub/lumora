import SwiftUI
import LumoraCore

/// Double-click-a-gap to merge every PDF page into one long sheet (and
/// double-click again to restore the gaps).
///
/// The catcher is a thin transparent strip sitting on each page boundary: when
/// gaps are visible the strip covers the gap itself; when the document is
/// already merged the strip sits on the seam so the action stays reversible.
/// Hovering shows a small pill explaining what the double-click will do — a
/// discoverability cue for a mouse-only gesture.
struct PageGapToggleLayer: View {
    @Environment(ReaderState.self) private var reader
    let bridge: PDFSurfaceBridge

    /// Page-boundary strips currently worth highlighting (hover feedback).
    @State private var hoveredStrip: CGRect?

    var body: some View {
        let _ = reader.displayTick
        ZStack(alignment: .topLeading) {
            ForEach(Array(strips().enumerated()), id: \.offset) { _, strip in
                stripView(strip)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Never steal drawing / erasing / text taps.
        .allowsHitTesting(reader.activeTool == .none && reader.notePanel == nil)
    }

    private func stripView(_ strip: CGRect) -> some View {
        Color.clear
            .frame(width: strip.width, height: strip.height)
            .contentShape(Rectangle())
            .offset(x: strip.minX, y: strip.minY)
            .onHover { inside in
                hoveredStrip = inside ? strip : (hoveredStrip == strip ? nil : hoveredStrip)
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onTapGesture(count: 2) {
                // 先让 PDF 层锚定当前页滑行合并，再同步状态；
                // 这样页面不会闪跳到别的页，过渡也是滑动的而不是硬切。
                let collapsed = !reader.pageGapsCollapsed
                bridge.setPageGaps(collapsed: collapsed, animated: true)
                withAnimation(.easeInOut(duration: 0.18)) {
                    reader.setPageGapsCollapsed(collapsed)
                }
            }
            .overlay {
                if hoveredStrip == strip {
                    hint(strip)
                        .allowsHitTesting(false)
                }
            }
    }

    private func hint(_ strip: CGRect) -> some View {
        HStack(spacing: 5) {
            Image(systemName: reader.pageGapsCollapsed
                  ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                .font(.system(size: 9, weight: .semibold))
            Text(L10n.shared.t(reader.pageGapsCollapsed ? "双击恢复页间距" : "双击合并页间距"))
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.10), radius: 4, y: 1)
    }

    // MARK: Geometry

    private func strips() -> [CGRect] {
        guard let pdfView = bridge.pdfView, let doc = pdfView.document else { return [] }
        var rects: [CGRect] = []
        rects.reserveCapacity(doc.pageCount)
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let nsRect = pdfView.convert(page.bounds(for: .mediaBox), from: page)
            let h = pdfView.bounds.height
            rects.append(CGRect(x: nsRect.minX, y: h - nsRect.maxY,
                                width: nsRect.width, height: nsRect.height))
        }
        return PageGapGeometry.boundaryStrips(
            pageRects: rects.sorted { $0.minY < $1.minY },
            visible: CGRect(origin: .zero, size: bridge.overlaySize()))
    }
}
