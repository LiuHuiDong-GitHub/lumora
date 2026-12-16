import SwiftUI
import LumoraCore

/// One row of the conversation-history popover: tap the title to switch back to
/// that thread, tap the red trash glyph to delete it (which also rewrites the
/// document's `.lumora` payload).
struct AiHistoryRow: View {
    @ObservedObject private var l10n = L10n.shared
    let conversation: AIConversation
    let isCurrent: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onSelect) {
                HStack(spacing: 10) {
                    Text(conversation.title)
                        .font(.system(size: 13))
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(conversation.messages.count) 条")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    if isCurrent {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(l10n.t("打开会话"))

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.red)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(l10n.t("删除该会话"))
            .accessibilityLabel(Text("\(conversation.title) \(l10n.t("删除该会话"))"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(isCurrent ? Color.accentColor.opacity(0.08) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
    }
}
