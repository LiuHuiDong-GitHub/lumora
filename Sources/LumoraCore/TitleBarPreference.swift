import Foundation

/// What a double-click on the window's top bar should do — macOS exposes this as
/// the `AppleActionOnDoubleClick` system preference (System Settings ▸ Desktop &
/// Dock ▸ “Double-click a window's title bar to…”).
///
/// Lumora draws its own title bar, so it has to honour that preference itself
/// (a plain SwiftUI/Hosting window doesn't get the zoom behaviour for free).
public enum TitleBarDoubleClickAction: String {
    case zoom        // 缩放 / 铺满屏幕
    case minimize    // 最小化
    case nothing     // 什么都不做

    /// `AppleActionOnDoubleClick` values are "Maximize", "Minimize", "None".
    public static let defaultsKey = "AppleActionOnDoubleClick"

    public static func forSystemPreference(_ value: String?) -> TitleBarDoubleClickAction {
        switch (value ?? "Maximize").lowercased() {
        case "minimize": return .minimize
        case "none": return .nothing
        default: return .zoom
        }
    }

    public static func from(defaults: UserDefaults) -> TitleBarDoubleClickAction {
        forSystemPreference(defaults.string(forKey: defaultsKey))
    }
}
