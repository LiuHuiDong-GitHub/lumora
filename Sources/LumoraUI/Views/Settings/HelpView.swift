import SwiftUI

/// Shared help content, used by the Settings “帮助与快捷键” tab and the
/// app's **Lumora Help** menu window.
public struct HelpContent: View {
    public init() {}

    private let shortcuts: [(String, String)] = [
        ("打开 PDF", "⌘O / 拖拽 PDF 到窗口"),
        ("打开示例文档", "⇧⌘D"),
        ("关闭当前文档", "⌘W"),
        ("从图标重新读入 .zip", "⌘L"),
        ("保存笔记", "⌘S"),
        ("显示目录", "⌘1"),
        ("显示缩略图", "⌘2"),
        ("搜索", "⌘3"),
        ("显示 / 隐藏侧边栏", "⌘0"),
        ("显示 / 隐藏 AI 面板", "⌘/"),
        ("实时语音输入", "⇧⌘M 或按住空格"),
        ("手写标注工具", "⌘D"),
        ("文字工具", "⌘T"),
        ("橡皮擦", "⌘E"),
        ("退出当前工具", "Esc"),
        ("全部收起工具", "⇧⌘H"),
        ("缩放", "触控板双指捏合 / Ctrl+滚轮")
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lumora Help").font(.system(size: 16, weight: .bold))
            Text("Lumora 是一个本地优先的 PDF 阅读器：目录 / 缩略图 / 全文搜索、手写与文字标注、笔记，以及可向 GPT-5.6 Sol 提问的 AI 面板。")
                .font(.system(size: 12)).foregroundStyle(.secondary)

            Divider()
            Text("阅读与目录").font(.system(size: 13, weight: .semibold))
            Text("• 电子书版 PDF 直接读取原生目录，不使用 AI。\n• 扫描版 PDF 会用 Apple Vision 真实识别文字，再由 DeepSeek（deepseek-chat）整理成目录。")
                .font(.system(size: 12)).foregroundStyle(.secondary)

            Divider()
            Text("快捷键").font(.system(size: 13, weight: .semibold))
            ForEach(shortcuts, id: \.0) { item in
                HStack {
                    Text(item.0).font(.system(size: 12))
                    Spacer()
                    Text(item.1).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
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
