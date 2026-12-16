import SwiftUI
import LumoraCore
#if canImport(AppKit)
import AppKit
#endif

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
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
        }
        .modifier(WindowDragModifier())
        // 双击顶栏 = 系统偏好里的「缩放 / 最小化 / 无」。Lumora 用的是自绘标题栏，
        // 所以这件事要自己做（普通 SwiftUI 窗口不会自动获得双击缩放）。
        .simultaneousGesture(TapGesture(count: 2).onEnded { TitleBarDoubleClick.perform() })
        .help(l10n.t("双击顶栏可缩放窗口"))
    }
}

/// Double-click behaviour for the custom title bar, matching System Settings.
enum TitleBarDoubleClick {
    static func perform() {
        #if canImport(AppKit)
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        switch TitleBarDoubleClickAction.from(defaults: .standard) {
        case .zoom:
            window.zoom(nil)
        case .minimize:
            window.miniaturize(nil)
        case .nothing:
            break
        }
        #endif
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
