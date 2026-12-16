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
/// notes — a short dashed line to a small note bubble. Clicking jumps to the
/// page and opens its note panel.
struct MiniMapNoteMarkers: View {
    @Environment(ReaderState.self) private var reader
    let bridge: PDFSurfaceBridge

    var body: some View {
        let _ = reader.displayTick
        ZStack(alignment: .topLeading) {
            ForEach(bridge.visiblePages(), id: \.self) { page in
                let count = reader.notes(onPage: page).count
                if count > 0, let rect = bridge.pageRect(page) {
                    Button {
                        reader.navigate(to: page)
                        reader.openNotesPanel(page: page)
                    } label: {
                        HStack(spacing: 0) {
                            DashedLine()
                                .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                .foregroundStyle(Color.orange.opacity(0.9))
                                .frame(width: 24, height: 1)
                            Image(systemName: "text.bubble.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.white)
                                .padding(5)
                                .background(Color.orange, in: Circle())
                        }
                    }
                    .buttonStyle(.plain)
                    .help("\(L10n.shared.t("笔记")) · \(count)")
                    .offset(x: rect.maxX - 32, y: rect.minY + 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
