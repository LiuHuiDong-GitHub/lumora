// MARK: - The virtual deck rendered in the PDF page flow

import SwiftUI
import LumoraCore
import LumoraUI

/// Overlays the deck on its *single* injected tall page, so it scrolls and zooms
/// with the real document exactly like PDF text. Laying the whole deck inside one
/// page is what makes the virtual pages read as one continuous sheet — there is
/// no page gap, seam or second white card anywhere inside it.
struct VirtualStudyLayer: View {
    @Environment(ReaderState.self) private var reader
    let bridge: PDFSurfaceBridge

    var body: some View {
        let _ = reader.displayTick   // re-layout as the surface scrolls / zooms
        ZStack(alignment: .topLeading) {
            if reader.hasVirtualPages {
                let visible = CGRect(origin: .zero, size: bridge.overlaySize())
                let logical = reader.virtualPageSize
                ForEach(Array(reader.virtualPages.enumerated()), id: \.offset) { idx, cardIDs in
                    let displayIndex = reader.virtualInsertIndex + idx
                    if let rect = bridge.rect(forDisplayIndex: displayIndex),
                       rect.intersects(visible), logical.width > 0, logical.height > 0 {
                        // Scale comes from the injected page's ACTUAL on-screen
                        // rect, so the deck stays locked to the PDF across scroll,
                        // zoom and re-opened documents.
                        let sx = rect.width / logical.width
                        let sy = rect.height / logical.height
                        StudyDeckView(cardIDs: cardIDs) { height in
                            // 报告内容高度 → 裁剪注入页。放到下一个 runloop 处理，
                            // 避免在 SwiftUI 更新过程中同步改状态触发未定义行为。
                            DispatchQueue.main.async {
                                bridge.preservingScroll {
                                    reader.updateVirtualPageContentHeight(height)
                                }
                            }
                        }
                        .frame(width: logical.width, height: logical.height)
                            .scaleEffect(x: sx, y: sy, anchor: .topLeading)
                            .frame(width: rect.width, height: rect.height,
                                   alignment: .topLeading)
                            .clipped()
                            .offset(x: rect.minX, y: rect.minY)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
