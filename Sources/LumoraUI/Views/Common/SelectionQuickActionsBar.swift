import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import LumoraCore

/// ChatGPT 网页版那种「选中文字后紧跟出现的小条」：两个按钮，Ask GPT 与
/// write notes。由阅读器放在选区上方居中（越界时自动翻到下方）。
public struct SelectionQuickActionsBar: View {
    @ObservedObject private var l10n = L10n.shared
    private let onAskGPT: () -> Void
    private let onWriteNotes: () -> Void

    public init(onAskGPT: @escaping () -> Void, onWriteNotes: @escaping () -> Void) {
        self.onAskGPT = onAskGPT
        self.onWriteNotes = onWriteNotes
    }

    public var body: some View {
        HStack(spacing: 0) {
            segment(title: "Ask GPT", symbol: "sparkles", action: onAskGPT)
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1, height: 18)
            segment(title: "write notes", symbol: "square.and.pencil", action: onWriteNotes)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 3)
    }

    private func segment(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(SelectableBarButtonStyle())
        .help(title == "Ask GPT" ? l10n.t("引用这段文字问 GPT")
                                 : l10n.t("给这段文字加涂鸦并写笔记"))
    }
}

/// 悬停浅色底、按下更深一档 —— 与系统菜单项的手感一致。
private struct SelectableBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(configuration.isPressed ? 0.18 : 0.0001))
            )
            .onHover { inside in
                if inside { NSCursor.pointingHand.set() }
            }
    }
}

#if canImport(AppKit)
import AppKit
#endif
