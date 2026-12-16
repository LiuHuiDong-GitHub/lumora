import SwiftUI
import LumoraCore

struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

/// The right-edge note marker: a dashed line + a bubble previewing the page's
/// note (text / ink / images) and a small red ✕ on its right that deletes the
/// page's notes (written back to `.lumora` by `ReaderState`).
public struct NotePreviewBadge: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    private let pageNotes: [Note]

    public init(pageNotes: [Note]) { self.pageNotes = pageNotes }

    private var page: Int { pageNotes.first?.pageNumber ?? 1 }

    private func openPanel() {
        reader.navigate(to: page)
        reader.openNotesPanel(page: page)
    }

    /// 右侧小关闭按钮：删除该页的笔记（同时写回 .lumora）。
    private func deletePageNotes() {
        withAnimation(.easeOut(duration: 0.15)) { _ = reader.deleteNotes(onPage: page) }
    }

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

    public var body: some View {
        HStack(spacing: 6) {
            previewBubble
            deleteBadge
        }
        .fixedSize(horizontal: true, vertical: true)
        .help("\(l10n.t("笔记")) · \(pageNotes.count)")
    }

    /// The dashed line + preview bubble; clicking it jumps to the page and opens
    /// the note panel.
    private var previewBubble: some View {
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
        .contentShape(Rectangle())
        .onTapGesture(perform: openPanel)
        .help("\(l10n.t("打开笔记"))")
    }

    /// Small ✕ badge on the right of the bubble — deletes the page's notes.
    private var deleteBadge: some View {
        Button(action: deletePageNotes) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
                .background(Circle().fill(Color.red.opacity(0.88)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(l10n.t("删除该页笔记"))
        .accessibilityLabel(Text("\(l10n.t("删除该页笔记"))"))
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
struct InkThumb: View {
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
