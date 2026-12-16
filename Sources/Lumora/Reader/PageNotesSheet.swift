import SwiftUI
import LumoraCore
import LumoraUI

/// Comment-style markers shown at the right edge of any visible page that has
/// notes — a short dashed line to a small note bubble that previews the note
/// content by default (up to 2 lines of text, or up to 2 thumbnails for ink /
/// image notes). Clicking jumps to the page and opens its note panel.
struct MiniMapNoteMarkers: View {
    @Environment(ReaderState.self) private var reader
    let bridge: PDFSurfaceBridge

    var body: some View {
        let _ = reader.displayTick
        ZStack(alignment: .topLeading) {
            ForEach(bridge.visiblePages(), id: \.self) { page in
                let pageNotes = reader.notes(onPage: page)
                if !pageNotes.isEmpty, let rect = bridge.pageRect(page) {
                    NotePreviewBadge(pageNotes: pageNotes)
                        .offset(x: rect.maxX - 42, y: rect.minY + 10)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
