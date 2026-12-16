import SwiftUI
import LumoraCore

/// Search panel: text field + scope + results. (Previously there was only a
/// scope picker and no way to type a query — that was the broken search.)
struct SearchListView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var reader = reader

        VStack(alignment: .leading, spacing: 10) {
            // Search field
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(l10n.t("搜索文档内容"), text: $reader.searchText)
                    .textFieldStyle(.plain)
                    .font(Lumora.Typo.body)
                    .focused($focused)
                    .onSubmit { reader.runSearch() }
                    .onChange(of: reader.searchFocusNonce) { _, _ in focused = true }
                if !reader.searchText.isEmpty {
                    Button { reader.searchText = ""; reader.searchResults = [] } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, 10)

            Picker("", selection: $reader.searchScope) {
                ForEach(SearchScope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .onChange(of: reader.searchScope) { _, _ in reader.runSearch() }

            // Scanned PDFs: tell the user text is being recognized for search.
            if reader.isScanned && reader.isOcrIndexing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(l10n.t("扫描件正在识别文字以支持搜索") + " · \(Int(reader.ocrIndexProgress * 100))%")
                        .font(Lumora.Typo.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
            }

            // Results
            if reader.searchResults.isEmpty {
                EmptyHint(symbol: "text.magnifyingglass",
                          title: reader.searchText.isEmpty ? l10n.t("输入关键词开始搜索") : l10n.t("没有匹配结果"),
                          subtitle: (reader.isScanned && reader.isOcrIndexing)
                            ? l10n.t("扫描件正在识别文字，完成后即可搜索全部页面")
                            : l10n.t("支持当前页与整个文档"))
            } else {
                Text("\(reader.searchResults.count) " + l10n.t("个结果"))
                    .font(Lumora.Typo.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)

                ForEach(reader.searchResults) { result in
                    SearchResultRow(result: result)
                }
            }
        }
        .padding(.top, 10)
        .task(id: reader.searchText) {
            // Light debounce so we don't search on every keystroke.
            try? await Task.sleep(nanoseconds: 250_000_000)
            if !Task.isCancelled { reader.runSearch() }
        }
    }
}

private struct SearchResultRow: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    let result: SearchResult
    @State private var hovered = false

    var body: some View {
        Button {
            reader.navigate(to: result.pageNumber)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(l10n.t("第") + " \(result.pageNumber) " + l10n.t("页"))
                    .font(Lumora.Typo.captionBold)
                    .foregroundStyle(Color.accentColor)
                Text(result.snippet)
                    .font(Lumora.Typo.callout)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .hoverHighlight(hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .padding(.horizontal, 6)
    }
}
