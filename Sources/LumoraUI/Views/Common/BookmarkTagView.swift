import SwiftUI
import LumoraCore
#if canImport(AppKit)
import AppKit
#endif

/// 页面右侧的书签小标签：平时只显示前几个字，点一下变成一行输入框改名字。
public struct BookmarkTagView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    let tag: Bookmark

    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    public init(tag: Bookmark) { self.tag = tag }

    public var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Lumora.Palette.bookmark)

            if editing {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5))
                    .frame(width: 88)
                    .focused($focused)
                    .onSubmit(commit)
                    .onExitCommand { editing = false }
            } else {
                Text(tag.shortTitle.isEmpty ? l10n.t("书签") : tag.shortTitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Lumora.Palette.bookmark.opacity(0.12),
                    in: Capsule())
        .overlay(Capsule().strokeBorder(Lumora.Palette.bookmark.opacity(0.35), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
        .contentShape(Capsule())
        .onTapGesture {
            if !editing {
                draft = tag.title
                editing = true
                DispatchQueue.main.async { focused = true }
            }
        }
        .contextMenu {
            Button(l10n.t("重命名")) {
                draft = tag.title
                editing = true
                DispatchQueue.main.async { focused = true }
            }
            Button(l10n.t("删除书签"), role: .destructive) {
                reader.removeBookmark(id: tag.id)
            }
        }
        .help(tag.title)
    }

    private func commit() {
        reader.renameBookmark(id: tag.id, title: draft)
        editing = false
    }
}

#if canImport(AppKit)
extension NSCursor {
    /// 用 SF Symbol 生成一个光标（书签放置模式用）。
    public static func imageCursor(symbol: String) -> NSCursor {
        let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        guard let symbolImage = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else {
            return .pointingHand
        }
        let size = NSSize(width: 20, height: 24)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.systemBlue.set()
        symbolImage.draw(in: NSRect(x: 2, y: 4, width: 16, height: 18),
                         from: .zero, operation: .sourceOver, fraction: 1)
        image.unlockFocus()
        // 热点放在笔尖位置（左下）。
        return NSCursor(image: image, hotSpot: NSPoint(x: 4, y: 4))
    }
}
#endif
