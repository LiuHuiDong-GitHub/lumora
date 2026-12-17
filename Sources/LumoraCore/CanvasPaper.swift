import Foundation

/// 手稿画布的纸张：白色 / 米色（护眼），用户可随时切换。
/// 归一化坐标与笔迹数据与纸张无关，切换只影响绘制，不丢任何笔迹。
public enum CanvasPaper: String, Codable, CaseIterable, Identifiable {
    case white
    case paper

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .white: return "白色画布"
        case .paper: return "米色画布"
        }
    }

    public var next: CanvasPaper {
        self == .white ? .paper : .white
    }
}
