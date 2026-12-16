import SwiftUI
import LumoraCore

/// Document outline tree. Expansion / bookmark / note state live in ReaderState.
struct OutlineView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if reader.outline.isEmpty {
                EmptyHint(symbol: "list.bullet.rectangle", title: l10n.t("暂无目录"),
                          subtitle: reader.hasDocument ? l10n.t("本文档没有可识别的目录") : l10n.t("打开 PDF 以查看目录"))
                    .padding(.top, 8)
            } else {
                ForEach(reader.displayOutline) { item in
                    OutlineRow(item: item, depth: 0)
                }
            }
        }
        .padding(.top, 4)
    }
}

struct OutlineRow: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    let item: OutlineItem
    let depth: Int
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                // Indentation
                ForEach(0..<depth, id: \.self) { _ in
                    Rectangle().fill(Color.clear).frame(width: 14)
                }

                // Expansion toggle
                if !item.children.isEmpty {
                    Button {
                        reader.toggleOutlineExpansion(id: item.id)
                    } label: {
                        Image(systemName: item.isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Rectangle().fill(Color.clear).frame(width: 14, height: 14)
                }

                Button {
                    if let vp = item.virtualPage { reader.navigate(toVirtualPage: vp) }
                    else { reader.navigate(to: item.pageNumber) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                        Text(item.virtualPage != nil
                             ? l10n.t("AI 导学 · 虚拟页")
                             : "\(l10n.t("第")) \(item.pageNumber) \(l10n.t("页"))")
                            .font(.system(size: 9.5, weight: .regular))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverHighlight(hovered)
                .onHover { hovered = $0 }

                // Markers — clickable: jump to the page and open notes/bookmark.
                HStack(spacing: 7) {
                    if item.hasBookmark {
                        Button {
                            if let vp = item.virtualPage { reader.navigate(toVirtualPage: vp) }
                            else { reader.navigate(to: item.pageNumber) }
                        } label: {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Lumora.Palette.bookmark)
                        }
                        .buttonStyle(.plain)
                        .help(l10n.t("书签"))
                    }
                    if item.hasNote {
                        Button {
                            if let vp = item.virtualPage {
                                reader.navigate(toVirtualPage: vp)
                            } else {
                                reader.navigate(to: item.pageNumber)
                                reader.openNotesPanel(page: item.pageNumber)
                            }
                        } label: {
                            Image(systemName: "note.text")
                                .font(.system(size: 11))
                                .foregroundStyle(Lumora.Palette.note)
                        }
                        .buttonStyle(.plain)
                        .help(l10n.t("笔记"))
                    }
                }
                .opacity((item.hasBookmark || item.hasNote) ? 1 : 0)
            }
            .padding(.vertical, 5)
            .padding(.leading, 4)

            if item.isExpanded {
                ForEach(item.children) { child in
                    OutlineRow(item: child, depth: depth + 1)
                }
            }
        }
    }
}
