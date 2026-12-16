import SwiftUI
import LumoraCore

/// Page thumbnails, centered in the sidebar; current page gets an accent ring.
struct ThumbnailsView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(spacing: 0) {
            if reader.pageCount == 0 {
                EmptyHint(symbol: "square.on.dashed.square", title: l10n.t("暂无缩略图"),
                          subtitle: l10n.t("打开 PDF 以生成页面缩略图"))
                    .padding(.top, 8)
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(1...reader.pageCount, id: \.self) { page in
                            ThumbCell(page: page)
                        }
                    }
                    .padding(.vertical, 10)
                }
                .frame(maxWidth: .infinity)
                .onAppear { prefetch(around: reader.currentPage) }
                .onChange(of: reader.currentPage) { _, page in prefetch(around: page) }
            }
        }
    }

    /// Nearest-first warm-up: current page outward within a small window.
    private func prefetch(around page: Int) {
        let size = CGSize(width: 300, height: 384)
        let pages = ((page - 4)...(page + 14)).filter { $0 >= 1 && $0 <= reader.pageCount }
        ThumbnailProvider.shared.prefetch(pages: Array(pages), size: size,
                                          document: reader.pdfService?.document)
    }
}

private struct ThumbCell: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    let page: Int
    @State private var image: Image?
    @State private var hovered = false

    var body: some View {
        Button {
            reader.navigate(to: page)
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let image {
                        image.resizable().interpolation(.medium)
                    } else {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.primary.opacity(0.08))
                            .overlay(Image(systemName: "doc.richtext").foregroundStyle(.tertiary))
                    }
                }
                .frame(width: 150, height: 192)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(reader.currentPage == page ? Lumora.Palette.accent : Color.primary.opacity(0.10),
                                lineWidth: reader.currentPage == page ? 2 : 1)
                }
                .shadow(color: .black.opacity(hovered ? 0.14 : 0.06), radius: hovered ? 6 : 2, y: hovered ? 4 : 1)
                .onHover { hovered = $0 }

                Text("\(page)")
                    .font(Lumora.Typo.caption)
                    .fontWeight(reader.currentPage == page ? .semibold : .regular)
                    .foregroundStyle(reader.currentPage == page ? Color.accentColor : Color.secondary.opacity(0.6))
            }
        }
        .buttonStyle(.plain)
        .task(id: reader.pdfInfo.fileURL) {
            guard image == nil else { return }
            let size = CGSize(width: 300, height: 384)
            if let cachedImg = ThumbnailProvider.shared.cached(page, size: size) {
                image = Image(platform: cachedImg)
                return
            }
            ThumbnailProvider.shared.image(page: page, size: size,
                                           document: reader.pdfService?.document) { img in
                if let img { image = Image(platform: img) }
            }
        }
    }
}
