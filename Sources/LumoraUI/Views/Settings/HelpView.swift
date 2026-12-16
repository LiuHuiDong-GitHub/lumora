import SwiftUI
import LumoraCore

/// Shared help content, used by the Settings “帮助与快捷键” tab and the
/// app's **Keyboard Shortcuts** menu window.
public struct HelpContent: View {
    public init() {}

    /// Menu commands — every entry here is a real `keyboardShortcut` in the
    /// File / Edit / View / Lumora menus.
    private let menuShortcuts: [(String, String)] = [
        ("打开 PDF", "⌘O"),
        ("关闭文档", "⌘W"),
        ("保存笔记文件", "⌘S"),
        ("载入笔记文件", "⇧⌘O"),
        ("查找", "⌘F"),
        ("显示目录", "⌘1"),
        ("显示缩略图", "⌘2"),
        ("搜索", "⌘3"),
        ("显示 / 隐藏侧边栏", "⌘0"),
        ("AI 导学 · 数学能力评估（数学书）", "⇧⌘G"),
        ("设置", "⌘,"),
        ("快捷键", "⌘?")
    ]

    /// No menu item exists for these, but the reader really responds to them.
    private let keyboardGestures: [(String, String)] = [
        ("拖拽 PDF 到窗口", "打开该 PDF"),
        ("Esc", "退出当前工具；收起 AI 面板"),
        ("按住空格", "实时语音输入（AI 面板打开时）"),
        ("触控板双指捏合 / Ctrl+滚轮", "页面缩放"),
        ("双击页与页之间的空隙", "合并为 0 间距（再双击恢复）")
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Keyboard Shortcuts").font(.system(size: 16, weight: .bold))
            Text("Lumora 是一个本地优先的 PDF 阅读器：目录 / 缩略图 / 全文搜索、手写与文字标注、笔记，以及可向 GPT-5.6 Sol 提问的 AI 面板。")
                .font(.system(size: 12)).foregroundStyle(.secondary)

            Divider()
            Text("阅读与目录").font(.system(size: 13, weight: .semibold))
            Text("• 电子书版 PDF 直接读取原生目录，不使用 AI。\n• 扫描版 PDF 会用 Apple Vision 真实识别文字，再由 DeepSeek（deepseek-chat）整理成目录。")
                .font(.system(size: 12)).foregroundStyle(.secondary)

            Divider()
            Text("菜单快捷键").font(.system(size: 13, weight: .semibold))
            ForEach(menuShortcuts, id: \.0) { item in
                row(item.0, item.1)
            }

            Divider()
            Text("键盘与鼠标手势").font(.system(size: 13, weight: .semibold))
            ForEach(keyboardGestures, id: \.0) { item in
                row(item.0, item.1)
            }
        }
    }

    private func row(_ title: String, _ shortcut: String) -> some View {
        HStack {
            Text(title).font(.system(size: 12))
            Spacer()
            Text(shortcut).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
        }
    }
}

public struct HelpWindowView: View {
    public init() {}
    public var body: some View {
        ScrollView { HelpContent().padding(24) }
            .frame(width: 440, height: 460)
    }
}
