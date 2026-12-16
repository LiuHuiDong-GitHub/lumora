import Foundation
import CoreGraphics

/// Which note the floating panel is editing right now.
///
/// A panel opened from an ink annotation carries that annotation's id; a panel
/// opened from the right-edge page marker is anchored to the page itself
/// (`page-<n>`), so the same page always reopens the same note.
public struct NotePanelTarget: Codable, Identifiable, Equatable {
    public var id: String { annotationID }
    public var annotationID: String
    public var pageNumber: Int

    public init(annotationID: String, pageNumber: Int) {
        self.annotationID = annotationID
        self.pageNumber = pageNumber
    }

    /// Stable anchor for a page whose note has no annotation yet.
    public static func pageAnchor(_ page: Int) -> String { "page-\(page)" }

    /// True when this target is the page-level anchor (not tied to ink).
    public var isPageAnchor: Bool { annotationID.hasPrefix("page-") }
}

/// Lifecycle of the floating note panel; drives the genie minimise animation.
public enum NotePanelPhase: String, Codable {
    case hidden
    case open
    /// Esc / outside click was received — the panel is shrinking into the
    /// page's right-edge note marker and hides itself when the animation ends.
    case minimizing
}

/// Persisted panel geometry. Stored in points relative to the reading area so
/// the panel reopens exactly where the user left it, on any window size.
public struct NotePanelFrame: Codable, Equatable {
    public static let minWidth: Double = 380
    public static let minHeight: Double = 300
    public static let defaultWidth: Double = 620
    public static let defaultHeight: Double = 500
    /// Level with the right-edge note marker, so the genie lands on it.
    public static let edgeMargin: Double = 10

    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    public init(rect: CGRect) {
        self.init(x: Double(rect.minX), y: Double(rect.minY),
                  width: Double(rect.width), height: Double(rect.height))
    }

    public var rect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    /// Untouched default — the UI centres a panel whose frame is still this.
    public static let `default` = NotePanelFrame(x: 0, y: 0,
                                                width: defaultWidth, height: defaultHeight)

    /// Fresh panel: centred in the reading area.
    public static func centered(in bounds: CGSize) -> NotePanelFrame {
        let w = min(defaultWidth, max(minWidth, Double(bounds.width) - 2 * edgeMargin))
        let h = min(defaultHeight, max(minHeight, Double(bounds.height) - 2 * edgeMargin))
        return NotePanelFrame(
            x: Double(bounds.width) / 2 - w / 2,
            y: Double(bounds.height) / 2 - h / 2,
            width: w, height: h
        ).clamped(in: bounds)
    }

    /// Keep the panel fully inside `bounds` and above the minimum usable size.
    /// Called for every move / resize step, so the border can never leave the
    /// app window.
    public func clamped(in bounds: CGSize) -> NotePanelFrame {
        let m = NotePanelFrame.edgeMargin
        let maxW = max(NotePanelFrame.minWidth, Double(bounds.width) - 2 * m)
        let maxH = max(NotePanelFrame.minHeight, Double(bounds.height) - 2 * m)
        let w = min(max(width, NotePanelFrame.minWidth), maxW)
        let h = min(max(height, NotePanelFrame.minHeight), maxH)
        let maxX = max(m, Double(bounds.width) - w - m)
        let maxY = max(m, Double(bounds.height) - h - m)
        return NotePanelFrame(x: min(max(x, m), maxX),
                              y: min(max(y, m), maxY),
                              width: w, height: h)
    }

    /// Drag-to-move step: translate by (dx, dy) inside `bounds`.
    public func moved(dx: Double, dy: Double, in bounds: CGSize) -> NotePanelFrame {
        var f = self
        f.x += dx
        f.y += dy
        return f.clamped(in: bounds)
    }

    /// Drag-a-corner step: resize from `corner` by (dx, dy) inside `bounds`.
    /// The opposite corner stays put and the size never drops below the minimum.
    public func resized(_ corner: NotePanelCorner, dx: Double, dy: Double,
                        in bounds: CGSize) -> NotePanelFrame {
        var x = self.x, y = self.y, w = self.width, h = self.height
        if corner.isLeading {
            let newW = max(NotePanelFrame.minWidth, w - dx)
            x += w - newW
            w = newW
        } else {
            w = max(NotePanelFrame.minWidth, w + dx)
        }
        if corner.isTop {
            let newH = max(NotePanelFrame.minHeight, h - dy)
            y += h - newH
            h = newH
        } else {
            h = max(NotePanelFrame.minHeight, h + dy)
        }
        return NotePanelFrame(x: x, y: y, width: w, height: h).clamped(in: bounds)
    }
}

/// 笔记面板的三个页签（文字 / 手稿 / 稿图）。用户在哪个页签写过东西，
/// 下次打开面板就回到那个页签。
public enum NotePanelMode: String, CaseIterable, Identifiable, Codable {
    case text, handwriting, images
    public var id: String { rawValue }
    /// Chinese source string (translated through `L10n.t` at the call site).
    public var title: String {
        switch self {
        case .text: return "文字"
        case .handwriting: return "手稿"
        case .images: return "稿图"
        }
    }
}

/// The four corners that can be dragged to resize the panel.
public enum NotePanelCorner: String, CaseIterable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing

    public var isLeading: Bool { self == .topLeading || self == .bottomLeading }
    public var isTop: Bool { self == .topLeading || self == .topTrailing }
}
