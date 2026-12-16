import SwiftUI
import LumoraCore

#if canImport(AppKit)
import AppKit
#endif

// MARK: - The one interaction entry point

public extension View {
    /// 笔记浮层面板的全部交互，一个函数搞定：
    ///
    /// * **移动** —— 按住面板里的非文字 / 非按钮 / 非内容区（标题栏、留白、圆角边）
    ///   即可自由拖动整个面板。
    /// * **拉伸** —— 按住四个圆角中的任意一个，可从该角缩放面板（对角固定）。
    /// * **边界** —— 每一步都会被 `NotePanelFrame.clamped(in:)` 夹回 `bounds`，
    ///   面板边框永远不会超出软件窗口。
    /// * **落盘** —— 松手时回调 `onCommit`，由调用方把尺寸 / 位置写进 `.lumora`。
    func notePanelInteraction(frame: Binding<NotePanelFrame>,
                              bounds: CGSize,
                              onCommit: @escaping (NotePanelFrame) -> Void) -> some View {
        modifier(NotePanelInteraction(frame: frame, bounds: bounds, onCommit: onCommit))
    }

    /// 标题栏等「显式拖拽区」复用同一套移动逻辑（同一个交互函数的轻量入口）。
    func notePanelMoveHandle(frame: Binding<NotePanelFrame>,
                             bounds: CGSize,
                             onCommit: @escaping (NotePanelFrame) -> Void) -> some View {
        gesture(NotePanelGestures.move(frame: frame, bounds: bounds, onCommit: onCommit))
    }
}

/// Gesture factories shared by the panel body and its drag handle, so both go
/// through exactly one implementation of move / resize maths.
enum NotePanelGestures {
    static func move(frame: Binding<NotePanelFrame>, bounds: CGSize,
                     onCommit: @escaping (NotePanelFrame) -> Void) -> some Gesture {
        // `.global` is essential: the panel's own position changes while the
        // drag runs, so a `.local` translation would keep snapping back to the
        // origin (the panel would feel glued in place). Global space keeps the
        // pointer delta independent of the panel moving under it.
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let base = DragSession.shared.origin ?? frame.wrappedValue
                if DragSession.shared.origin == nil { DragSession.shared.origin = base }
                frame.wrappedValue = base.moved(dx: Double(value.translation.width),
                                                dy: Double(value.translation.height),
                                                in: bounds)
            }
            .onEnded { _ in
                DragSession.shared.origin = nil
                onCommit(frame.wrappedValue)
            }
    }

    static func resize(corner: NotePanelCorner, frame: Binding<NotePanelFrame>, bounds: CGSize,
                       onCommit: @escaping (NotePanelFrame) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let key = corner.rawValue
                let base = DragSession.shared.resizeOrigin[key] ?? frame.wrappedValue
                if DragSession.shared.resizeOrigin[key] == nil {
                    DragSession.shared.resizeOrigin[key] = base
                }
                frame.wrappedValue = base.resized(corner,
                                                  dx: Double(value.translation.width),
                                                  dy: Double(value.translation.height),
                                                  in: bounds)
            }
            .onEnded { _ in
                DragSession.shared.resizeOrigin[corner.rawValue] = nil
                onCommit(frame.wrappedValue)
            }
    }
}

/// Remembers where a move / resize started, so the panel follows the pointer
/// instead of accumulating deltas. Touched only from gesture callbacks (main
/// thread), so it stays a plain singleton.
private final class DragSession {
    static let shared = DragSession()
    var origin: NotePanelFrame?
    var resizeOrigin: [String: NotePanelFrame] = [:]
}

// MARK: - Modifier

private struct NotePanelInteraction: ViewModifier {
    @Binding var frame: NotePanelFrame
    let bounds: CGSize
    let onCommit: (NotePanelFrame) -> Void
    @ObservedObject private var l10n = L10n.shared
    @State private var hoveringCorner: NotePanelCorner?
    @State private var hoveringBody = false

    func body(content: Content) -> some View {
        // 拖拽底面在内容之下（底部留白 / 圆角边都能拖），四个角把手用 overlay
        // 对齐到四个角，不依赖手算坐标 —— 四个角都能拉伸。
        content
            .background(dragSurface)
            .overlay(alignment: .topLeading) { cornerHandle(.topLeading) }
            .overlay(alignment: .topTrailing) { cornerHandle(.topTrailing) }
            .overlay(alignment: .bottomLeading) { cornerHandle(.bottomLeading) }
            .overlay(alignment: .bottomTrailing) { cornerHandle(.bottomTrailing) }
    }

    /// Whole-panel drag surface, sitting *below* the content so dragging any
    /// non-content chrome (padding, gaps, empty canvas margin) moves the panel
    /// while text / buttons / galleries keep their own gestures.
    private var dragSurface: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(Rectangle())
            .gesture(NotePanelGestures.move(frame: $frame, bounds: bounds, onCommit: onCommit))
            .onHover { inside in
                hoveringBody = inside
                cursor(inside ? .openHand : .arrow)
            }
    }

    private func cornerHandle(_ corner: NotePanelCorner) -> some View {
        let s: CGFloat = 24
        return ZStack {
            // Gesture + hit shape live on the whole handle; the dot must not
            // swallow the drag (a hit on a child with no gesture would never
            // reach the gesture attached below it).
            Color.clear
            Circle()
                .fill(hoveringCorner == corner ? Color.accentColor : Color.primary.opacity(0.18))
                .frame(width: hoveringCorner == corner ? 8 : 5,
                       height: hoveringCorner == corner ? 8 : 5)
                .animation(.easeOut(duration: 0.12), value: hoveringCorner)
                .allowsHitTesting(false)
        }
        .frame(width: s, height: s)
        .contentShape(Rectangle())
        .gesture(NotePanelGestures.resize(corner: corner, frame: $frame,
                                          bounds: bounds, onCommit: onCommit))
        .onHover { inside in
            hoveringCorner = inside ? corner : (hoveringCorner == corner ? nil : hoveringCorner)
            cursor(inside ? .crosshair : .arrow)
        }
        .help(l10n.t("拖动此角可缩放面板"))
    }

    private func cursor(_ kind: CursorKind) {
        #if canImport(AppKit)
        switch kind {
        case .openHand: NSCursor.openHand.set()
        case .crosshair: NSCursor.crosshair.set()
        case .arrow: NSCursor.arrow.set()
        }
        #endif
    }

    private enum CursorKind { case openHand, crosshair, arrow }
}
