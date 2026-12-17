import Foundation
import Combine

/// App-wide language for the UI chrome (menus, panels, hints).
/// Chinese literals double as keys: `L10n.shared.t("打开 PDF…")` returns the
/// English translation when the app language is English, otherwise the same
/// Chinese string — so new UI text never has to be registered to work.
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case zh
    case en

    public var id: String { rawValue }

    /// Name in its own language (as language pickers do).
    public var displayName: String {
        switch self {
        case .zh: return "中文"
        case .en: return "English"
        }
    }
}

@MainActor
public final class L10n: ObservableObject {
    public static let shared = L10n()

    private static let storageKey = "appLanguage"

    @Published public var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.storageKey)
        }
    }

    private init() {
        // Test/debug override: LUMORA_LANG=en forces English without touching prefs.
        if let raw = ProcessInfo.processInfo.environment["LUMORA_LANG"],
           let forced = AppLanguage(rawValue: raw) {
            language = forced
            return
        }
        let raw = UserDefaults.standard.string(forKey: Self.storageKey) ?? ""
        language = AppLanguage(rawValue: raw) ?? .zh
    }

    public var isEnglish: Bool { language == .en }

    /// Translate a Chinese UI string into the current language.
    public func t(_ zh: String) -> String {
        guard language == .en else { return zh }
        return Self.english[zh] ?? zh
    }

    /// String with runtime parameters, e.g. `t("第 %d 页", page)`.
    public func t(_ zh: String, _ args: CVarArg...) -> String {
        String(format: zh, arguments: args)
    }

    // MARK: - English table (keyed by the Chinese source string)

    private static let english: [String: String] = [
        // File menu
        "打开 PDF…": "Open PDF…",
        "打开 PDF": "Open PDF",
        "或把 PDF 文件拖到这里 · ⌘O": "or drop a PDF here · ⌘O",
        "打开示例文档": "Open Sample Document",
        "保存笔记文件…": "Save Notes File…",
        "载入笔记文件…": "Load Notes File…",
        "关闭文档": "Close Document",
        "打开最近 PDF": "Open Recent PDF",
        "清除菜单": "Clear Menu",
        "无最近文件": "No Recent Files",
        "松开以打开 PDF": "Release to open PDF",
        "可直接将 PDF 拖拽到此窗口打开": "Drag a PDF into this window to open it",
        "PDF 书学习 AI 系统 · 阅读、标注、与 AI 对话":
            "PDF study AI · read, annotate and chat",

        // View / tools menus
        "显示目录": "Show Outline",
        "显示缩略图": "Show Thumbnails",
        "搜索": "Search",
        "显示 / 隐藏侧边栏": "Show / Hide Sidebar",
        "阅读背景": "Reading Background",
        "毛玻璃": "Glass",
        "白色": "White",
        "Chrome 背景": "Chrome",
        "暗灰": "Dark Gray",
        "标注工具": "Annotation Tools",
        "手写标注": "Ink Annotation",
        "添加文字": "Add Text",
        "橡皮擦": "Eraser",
        "退出当前工具": "Exit Current Tool",
        "全部收起": "Collapse All",
        "设置…": "Settings…",
        "快捷键": "Keyboard Shortcuts",
        "笔记面板空提示": "Nothing yet — write a line or sketch here; edits save themselves.",
        "笔记自动保存 · 按Esc键可退出笔记": "Notes auto-save · press Esc to leave the note",
        "打开笔记": "Open Note",
        "删除该页笔记": "Delete This Page's Note",
        "拖动移动面板": "Drag to move the panel",
        "稿纸": "Sheet",
        "连接 iPad / iPhone 写稿": "Write on iPad / iPhone",
        "画布提示": "Write on the canvas; a connected iPad or tablet enables pen input",
        "图库提示": "Images are shown here in the order you add them",
        "笔记与面板位置自动保存": "Note and panel position auto-save",
        "工具": "Tools",
        "显示全部工具": "Show All Tools",
        "笔迹颜色": "Ink Color",
        "文字颜色": "Text Color",
        "文字大小": "Text Size",
        "选择颜色": "Choose Color",
        "当前颜色": "Current Color",
        "红色": "Red",
        "绿色": "Green",
        "蓝色": "Blue",
        "黑色": "Black",

        // AI menu & panel
        "AI 学习": "AI Study",
        "AI 导学": "AI Guide",
        "AI 导学 · 数学能力评估": "AI Guide · Math Readiness",
        "开始数学能力评估": "Start Math Assessment",
        "重新生成测试题": "Regenerate Test",
        "正在生成分级测试题…": "Generating graded questions…",
        "正在生成诊断报告…": "Generating diagnosis report…",
        "正在分析本书是否含数学内容…": "Analyzing whether this book contains math…",
        "本书不包含数学公式": "This book has no math formulas",
        "用 write notes 手写填入": "Fill via write notes",
        "显示/隐藏 AI 面板": "Show / Hide AI Panel",
        "实时语音输入": "Live Voice Input",
        "Lumora 学习助手": "Lumora Study Assistant",
        "切换面板位置": "Toggle Panel Position",
        "移到右侧": "Move to the right",
        "移回中间": "Move to the center",
        "收起": "Collapse",
        "继续提问…": "Ask a follow-up…",
        "正在思考…": "Thinking…",
        "复制": "Copy",
        "分享": "Share",
        "开始你的第一个提问": "Ask your first question",
        "也可以从页面手写标注旁点击“Ask ChatGPT”":
            "You can also tap “Ask ChatGPT” next to an ink annotation",
        "输入问题；按住空格可持续录音…": "Ask a question — hold Space to dictate…",
        "停止录音": "Stop Recording",

        // Settings
        "通用": "General",
        "AI 接口": "AI API",
        "帮助与快捷键": "Help & Shortcuts",
        "语言": "Language",
        "模型": "Model",
        "保存": "Save",
        "已保存": "Saved",
        "界面不显示缩放百分比，仅在此说明操作方式。":
            "Zoom percentage is hidden; this note just explains the controls.",
        "仅用于扫描版 PDF 的目录整理；电子书版 PDF 不使用 AI。":
            "Only used to clean up outlines of scanned PDFs; text-layer PDFs never use AI.",
        "中文": "Chinese",

        // Sidebar / hints
        "目录": "Outline",
        "缩略图": "Thumbnails",
        "笔记": "Notes",
        "无目录": "No outline",
        "搜索文档内容": "Search document",
        "暂无结果": "No results",

        // Misc
        "写笔记": "Write Note",
        "保存笔记": "Save Note",
        "取消": "Cancel",
        "删除": "Delete",
        "第": "Page",
        "页": "",
        "未打开文档": "No document",
        "暂无缩略图": "No thumbnails",
        "打开 PDF 以生成页面缩略图": "Open a PDF to generate thumbnails",
        "暂无目录": "No outline",
        "本文档没有可识别的目录": "This document has no recognizable outline",
        "打开 PDF 以查看目录": "Open a PDF to view its outline",
        "输入关键词开始搜索": "Type a keyword to search",
        "新建会话": "New conversation",
        "新会话": "New conversation",
        "聊天历史": "Chat history",
        "对话历史": "Conversation history",
        "打开会话": "Open conversation",
        "删除该会话": "Delete conversation",
        "收起工具": "Collapse tools",
        "展开工具": "Expand tools",
        "手稿": "Handwriting",
        "稿图": "Image gallery",
        "文字": "Text",
        "在画布上书写；连接 iPad 或手写板后可用触控笔输入": "Write on the canvas; connect an iPad or stylus tablet for pen input",
        "清空": "Clear",
        "添加手稿图片": "Add manuscript images",
        "添加纸稿照片": "Add sheet photos",
        "按顺序添加的纸稿照片会显示在图库中": "Photos you add are shown in order in the gallery",
        "按顺序添加的图片会显示在图库中": "Images appear in the gallery in the order added",
        "没有匹配结果": "No matches",
        "支持当前页与整个文档": "Searches the current page and the whole document",
        "个结果": "results",
        "书签": "Bookmark",
        "引用笔迹": "Quoted ink",
        "引用内容": "Quoted content",
        "请解释我引用的这段内容。": "Please explain the content I quoted.",
        "Esc 键退出": "Esc to exit",
        "展开目录": "Show outline",
        "关闭": "Close",
        "发送": "Send",
        "询问 Lumora，或就当前内容提问…": "Ask Lumora about the current page…",
        "向 AI 提问（点击展开）": "Ask AI (click to expand)",
        "实时语音识别": "Live speech recognition",
        "删除笔迹": "Delete ink",
        "方式": "Mode",
        "打字": "Type",
        "上传草稿纸照片": "Upload a handwritten draft photo",
        "设置": "Settings",
        "暂无笔记": "No notes yet",
        "生成中…": "Generating…"
    ]
}
