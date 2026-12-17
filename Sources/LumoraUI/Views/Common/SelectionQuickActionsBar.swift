import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import LumoraCore

/// ChatGPT 网页版那种「选中文字后紧跟出现的小条」：两个按钮，Ask GPT 与
/// write notes。由阅读器放在选区上方居中（越界时自动翻到下方）。
///
/// 样式与笔迹气泡里的双按钮完全一致（共用 `DualActionBar`）：纯文字、
/// 同一套内边距与圆角，两处不会再长得不一样。
public struct SelectionQuickActionsBar: View {
    @ObservedObject private var l10n = L10n.shared
    private let onAskGPT: () -> Void
    private let onWriteNotes: () -> Void

    public init(onAskGPT: @escaping () -> Void, onWriteNotes: @escaping () -> Void) {
        self.onAskGPT = onAskGPT
        self.onWriteNotes = onWriteNotes
    }

    public var body: some View {
        DualActionBar(
            leading: .init(title: "Ask GPT", action: onAskGPT),
            trailing: .init(title: "write notes", action: onWriteNotes)
        )
        .help(l10n.t("引用这段文字问 GPT，或给这段文字加涂鸦并写笔记"))
    }
}
