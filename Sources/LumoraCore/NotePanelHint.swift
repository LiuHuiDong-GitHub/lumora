import Foundation

/// 「当天首次进入 write notes」才展示一次的占位提示。
///
/// 取代了原来常驻在面板右下角的那颗提示胶囊：用户当天第一次打开笔记面板时，
/// 空白的文字区域中央会出现一行轻提示「笔记自动保存 · 按Esc键可退出笔记」，
/// 之后当天不再重复出现。日期存在 `UserDefaults` 里，跨启动记忆。
public enum NotePanelHint {
    /// `yyyy-MM-dd` of the last day the hint was shown.
    public static let defaultsKey = "lumora.notePanel.hintShownOn"

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    public static func dayKey(for date: Date) -> String {
        dayFormatter.string(from: date)
    }

    /// True when the hint hasn't been shown yet today.
    public static func shouldShow(now: Date = Date(),
                                  defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: defaultsKey) != dayKey(for: now)
    }

    /// Remember that today's hint has been seen.
    public static func markShown(now: Date = Date(),
                                 defaults: UserDefaults = .standard) {
        defaults.set(dayKey(for: now), forKey: defaultsKey)
    }

    /// Text shown inside the empty editor on the first entry of the day.
    public static let placeholder = "笔记自动保存 · 按Esc键可退出笔记"
}
