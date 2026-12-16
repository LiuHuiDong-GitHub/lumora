import Foundation

public enum SidebarTab: String, CaseIterable, Identifiable {
    case outline = "目录"
    case thumbnails = "缩略图"
    case search = "搜索"
    public var id: String { rawValue }
    public var symbol: String {
        switch self {
        case .outline:    return "list.bullet.indent"
        case .thumbnails: return "square.grid.2x2"
        case .search:     return "magnifyingglass"
        }
    }
}

public enum AiPanelMode: Equatable {
    case collapsed, input, bottom, side
}

/// One-shot navigation request: the PDF surface jumps only when the token id
/// changes, so ordinary state changes never fight the user's scroll.
public struct PageNavRequest: Equatable {
    public var id: UUID
    public var page: Int
    /// When set, jump to this 0-based **display** index (which may be a virtual
    /// study page). Otherwise the surface maps `page` (a real PDF page).
    public var displayPage: Int?
    public init(id: UUID = UUID(), page: Int, displayPage: Int? = nil) {
        self.id = id; self.page = page; self.displayPage = displayPage
    }
}
