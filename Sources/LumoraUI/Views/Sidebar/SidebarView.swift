import SwiftUI
import LumoraCore

/// Left sidebar: brand header, segmented tabs, and the active panel content.
/// Uses native vibrancy (.thinMaterial) so it reads as a real macOS sidebar,
/// independent of the PDF canvas theme.
public struct SidebarView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            Divider().opacity(0.5)
            content
        }
        .frame(width: Lumora.Metric.sidebarWidth)
        .frame(maxHeight: .infinity)
        // 半透明毛玻璃 + 右缘细线 + 轻投影 → 悬浮玻璃感（毛玻璃版式）。
        .background { GlassLayerBackground(.sidebar) }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            AppIconMark(size: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text("Lumora")
                    .font(.system(size: 15, weight: .semibold))
                Text(reader.pdfInfo.fileName.isEmpty ? l10n.t("未打开文档") : reader.pdfInfo.fileName)
                    .font(Lumora.Typo.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    // MARK: Tabs

    private var tabBar: some View {
        @Bindable var reader = reader
        return Picker("", selection: $reader.sidebarTab) {
            ForEach(SidebarTab.allCases) { tab in
                Text(l10n.t(tab.rawValue)).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        ScrollView {
            Group {
                switch reader.sidebarTab {
                case .outline:     OutlineView()
                case .thumbnails:  ThumbnailsView()
                case .search:      SearchListView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
    }
}
