import SwiftUI

#if os(macOS)
import AppKit

/// Invisible overlay that reports **right clicks** to SwiftUI, while letting
/// left clicks fall through to the button underneath.
/// Used by the tool rail so a right-click can open a rich popover (colour
/// swatches + a size slider) instead of a limited system menu.
struct RightClickCatcher: NSViewRepresentable {
    var action: () -> Void

    func makeNSView(context: Context) -> NSView { CatcherView(action: action) }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? CatcherView)?.action = action
    }

    final class CatcherView: NSView {
        var action: () -> Void

        init(action: @escaping () -> Void) {
            self.action = action
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("unsupported") }

        /// Only claim right-button events; left clicks go to the SwiftUI button.
        override func hitTest(_ point: NSPoint) -> NSView? {
            switch NSApp.currentEvent?.type {
            case .rightMouseDown, .rightMouseUp, .otherMouseDown:
                return self
            default:
                return nil
            }
        }

        override func rightMouseDown(with event: NSEvent) {
            action()
        }
    }
}

#else

/// Non-AppKit fallback (no right-click gesture available).
struct RightClickCatcher: View {
    var action: () -> Void
    var body: some View { Color.clear }
}

#endif
