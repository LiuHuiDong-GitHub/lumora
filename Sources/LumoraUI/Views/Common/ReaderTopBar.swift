import SwiftUI
import LumoraCore

/// Custom title bar: left = logo + app name; center = current PDF name + page.
/// (The page readout moved here from the old bottom-right pill, per design.)
public struct ReaderTopBar: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    public var leadingInset: CGFloat

    public init(leadingInset: CGFloat = 12) { self.leadingInset = leadingInset }

    public var body: some View {
        ZStack {
            // Center: file name + page
            HStack(spacing: 8) {
                if reader.hasDocument {
                    Text(reader.pdfInfo.fileName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(l10n.t("第") + " \(reader.currentPage) / \(max(1, reader.pageCount)) " + l10n.t("页"))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: 520)

            // Left: brand
            HStack(spacing: 7) {
                AppIconMark(size: 16)
                Text("Lumora")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
            }
            .padding(.leading, leadingInset)
        }
        .frame(height: 24)   // 1/5 shorter than the previous 30pt bar
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
        }
        .modifier(WindowDragModifier())
    }
}

/// Lets the custom (title-bar-less) top bar drag the window, when supported.
private struct WindowDragModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        if #available(macOS 15.0, *) {
            content.gesture(WindowDragGesture())
        } else {
            content
        }
        #else
        content
        #endif
    }
}
