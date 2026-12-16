import SwiftUI
import LumoraCore

/// Identifiable wrapper so a page number can drive `.sheet(item:)`.
struct NotePage: Identifiable { let id: Int }

private struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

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
                    MiniNoteMarker(pageNotes: pageNotes)
                        .offset(x: rect.maxX - 42, y: rect.minY + 10)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A single page's comment-style marker: dashed line + a bubble that previews
/// the note content by default (2 lines of text, or up to 2 thumbnails).
private struct MiniNoteMarker: View {
    @Environment(ReaderState.self) private var reader
    let pageNotes: [Note]

    private var hasGraphics: Bool {
        pageNotes.contains { !$0.handwritingStrokes.isEmpty || !$0.imageDataBase64s.isEmpty }
    }
    private var textPreview: String {
        pageNotes.first {
            !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }?.content.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    private var thumbs: [(image: PlatformImage?, strokes: [Stroke])] {
        let all: [(PlatformImage?, [Stroke])] = pageNotes.flatMap { note -> [(PlatformImage?, [Stroke])] in
            var out: [(PlatformImage?, [Stroke])] = [(nil, note.handwritingStrokes)]
            for b64 in note.imageDataBase64s {
                if let d = Data(base64Encoded: b64), let img = PlatformImage(data: d) {
                    out.append((img, []))
                }
            }
            return out
        }
        return Array(all.prefix(2))
    }

    var body: some View {
        Button {
            let page = pageNotes.first?.pageNumber ?? 1
            reader.navigate(to: page)
            reader.openNotesPanel(page: page)
        } label: {
            HStack(spacing: 0) {
                DashedLine()
                    .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(Color.orange.opacity(0.9))
                    .frame(width: 20, height: 1)

                if hasGraphics {
                    HStack(spacing: 4) {
                        ForEach(Array(thumbs.enumerated()), id: \.offset) { _, item in
                            thumbView(item)
                        }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.35)))
                } else {
                    Text(textPreview)
                        .font(.system(size: 11))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .frame(width: 132, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.35)))
                }
            }
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: true)
        .help("\(L10n.shared.t("笔记")) · \(pageNotes.count)")
    }

    @ViewBuilder private func thumbView(_ item: (image: PlatformImage?, strokes: [Stroke])) -> some View {
        Group {
            if let img = item.image {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else if !item.strokes.isEmpty {
                InkThumb(strokes: item.strokes, size: 30)
            } else {
                Image(systemName: "scribble.variable")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10)))
    }
}

/// Tiny ink thumbnail used inside the note preview bubble.
private struct InkThumb: View {
    let strokes: [Stroke]
    let size: CGFloat
    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, sz in
                for st in strokes where st.points.count > 1 {
                    var path = Path()
                    path.move(to: CGPoint(x: st.points[0].x * sz.width, y: st.points[0].y * sz.height))
                    for p in st.points.dropFirst() {
                        path.addLine(to: CGPoint(x: p.x * sz.width, y: p.y * sz.height))
                    }
                    ctx.stroke(path,
                               with: .color(Color(hex: st.colorHex)),
                               lineWidth: CGFloat(st.lineWidth) * max(sz.width / 30, 1))
                }
            }
            .frame(width: size, height: size)
        }
    }
}

/// Lists (and lets you edit) the notes on a single page.
struct PageNotesSheet: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.dismiss) private var dismiss
    let page: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("\(l10n.t("第")) \(page) \(l10n.t("页笔记"))", systemImage: "note.text")
                    .font(.headline)
                Spacer()
                Button(l10n.t("完成")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            let pageNotes = reader.notes(onPage: page)
            if pageNotes.isEmpty {
                Text(l10n.t("这一页还没有笔记"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(pageNotes) { note in
                            NoteCard(note: note)
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 440, height: 380)
    }
}

private struct NoteCard: View {
    @Environment(ReaderState.self) private var reader
    let note: Note
    @State private var text: String

    init(note: Note) {
        self.note = note
        _text = State(initialValue: note.content)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(note.createdAt.prefix(10)))
                .font(.caption2).foregroundStyle(.tertiary)
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 70)
                .padding(6)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                .onChange(of: text) { _, v in
                    reader.updateNote(id: note.id, content: v)
                }
        }
        .padding(10)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }
}
