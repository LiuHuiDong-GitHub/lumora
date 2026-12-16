import SwiftUI
import LumoraCore

/// Central design tokens shared by macOS + iPad so both platforms feel like the
/// same product.
public enum Lumora {
    public enum Metric {
        public static let sidebarWidth: CGFloat = 288
        public static let toolbarSize: CGFloat = 40
        public static let pageRadius: CGFloat = 8
        public static let cardRadius: CGFloat = 16
        public static let controlRadius: CGFloat = 10
        public static let pageGap: CGFloat = 24
        public static let contentMaxWidth: CGFloat = 900
    }

    public enum Typo {
        public static let largeTitle = Font.system(size: 17, weight: .semibold)
        public static let title      = Font.system(size: 14, weight: .semibold)
        public static let body       = Font.system(size: 13, weight: .regular)
        public static let callout    = Font.system(size: 12, weight: .regular)
        public static let caption    = Font.system(size: 11, weight: .regular)
        public static let captionBold = Font.system(size: 11, weight: .semibold)
        public static let mono       = Font.system(size: 12, design: .monospaced)
    }

    public enum Palette {
        public static let accent    = Color.accentColor
        public static let bookmark  = Color.blue
        public static let note      = Color.green
        public static let danger    = Color.red
        public static let secondary = Color.secondary
        public static let separator = Color.primary.opacity(0.08)
        public static let hover     = Color.primary.opacity(0.06)
        public static let selection = Color.accentColor.opacity(0.14)
    }

    /// Reading-canvas background per theme. `.glass` is deliberately clear so
    /// the caller can mount a translucent material behind the pages.
    public static func canvas(_ theme: BackgroundTheme) -> Color {
        switch theme {
        case .glass:  return .clear
        case .white:  return Color(adaptiveGray: 1.0, dark: 0.12)
        case .chrome: return Color(rgb: 40, 40, 40)   // 暗灰 #282828
        }
    }
}

extension Color {
    /// Fixed sRGB colour from 0…255 components.
    init(rgb r: Double, _ g: Double, _ b: Double) {
        self.init(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: 1)
    }
}

// MARK: - Cross-platform colour / image shims

#if canImport(AppKit)
import AppKit
typealias PlatformColor = NSColor
#elseif canImport(UIKit)
import UIKit
typealias PlatformColor = UIColor
#endif

extension Color {
    /// A neutral grey that adapts to light / dark appearance.
    init(adaptiveGray light: Double, dark: Double) {
        #if canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(white: isDark ? dark : light, alpha: 1)
        })
        #elseif canImport(UIKit)
        self.init(uiColor: UIColor { trait in
            UIColor(white: trait.userInterfaceStyle == .dark ? dark : light, alpha: 1)
        })
        #endif
    }
}

extension Image {
    /// Build a SwiftUI `Image` from a platform raster image (Core's PlatformImage).
    init(platform: PlatformImage) {
        #if canImport(AppKit)
        self.init(nsImage: platform)
        #elseif canImport(UIKit)
        self.init(uiImage: platform)
        #endif
    }
}

// MARK: - Shared view modifiers

/// Which side of the anchor the hover tooltip pops out on.
public enum TipSide { case leading, trailing }

public extension View {
    /// macOS tooltip; no-op on iPad.
    @ViewBuilder func pointerHelp(_ text: String) -> some View {
        #if os(macOS)
        self.help(text)
        #else
        self
        #endif
    }

    /// Custom hover tooltip that appears after `delay` (default 0.5s) instead of
    /// the slow system `.help`. `side` picks which edge the bubble pops out on.
    func hoverTip(_ text: String, side: TipSide = .leading, delay: Double = 0.5) -> some View {
        modifier(HoverTipModifier(text: text, side: side, delay: delay))
    }

    func hoverHighlight(_ isHovered: Bool, radius: CGFloat = 8) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(isHovered ? Lumora.Palette.hover : Color.clear)
        )
    }
}

/// Renders a small floating text bubble beside its anchor after a short hover
/// dwell (0.5s), without stealing focus or clipping the underlying UI.
struct HoverTipModifier: ViewModifier {
    let text: String
    let side: TipSide
    let delay: Double

    @State private var hovering = false
    @State private var visible = false
    @State private var showTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onHover { isIn in
                hovering = isIn
                showTask?.cancel()
                if isIn, !text.isEmpty {
                    showTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(delay))
                        guard !Task.isCancelled, hovering else { return }
                        withAnimation(.easeOut(duration: 0.12)) { visible = true }
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.10)) { visible = false }
                }
            }
            .onDisappear { showTask?.cancel() }
            .overlay(alignment: side == .leading ? .leading : .trailing) {
                if visible, !text.isEmpty {
                    TipBubble(text: text)
                        .alignmentGuide(side == .leading ? .leading : .trailing) { d in
                            side == .leading ? d[.trailing] + 8 : d[.leading] - 8
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
    }
}

/// Tracks which tooltip bubbles have already been shown today so each button
/// only tips once per day (keyed by date + button id).
public struct TipTracker {
    public static let shared = TipTracker()
    private let defaults = UserDefaults.standard
    private init() {}

    private var dayKey: String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: Date())
    }

    func cacheKey(for id: String) -> String { "tipShown.\(dayKey).\(id)" }

    func isShown(_ id: String) -> Bool {
        defaults.bool(forKey: cacheKey(for: id))
    }

    func markShown(_ id: String) {
        defaults.set(true, forKey: cacheKey(for: id))
    }
}

/// Same hover-tip behavior as `HoverTipModifier`, but only shown the first time
/// the user hovers this specific button each calendar day.
extension View {
    func hoverTipOnce(_ text: String, id: String,
                      side: TipSide = .leading, delay: Double = 0.5) -> some View {
        modifier(HoverTipOnceModifier(text: text, id: id, side: side, delay: delay))
    }
}

struct HoverTipOnceModifier: ViewModifier {
    let text: String
    let id: String
    let side: TipSide
    let delay: Double

    @State private var hovering = false
    @State private var visible = false
    @State private var showTask: Task<Void, Never>?

    private var cacheKey: String { TipTracker.shared.cacheKey(for: id) }

    func body(content: Content) -> some View {
        content
            .onHover { isIn in
                hovering = isIn
                if isIn, !TipTracker.shared.isShown(id), !text.isEmpty {
                    showTask?.cancel()
                    showTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(delay))
                        guard !Task.isCancelled, hovering, !TipTracker.shared.isShown(id) else { return }
                        TipTracker.shared.markShown(id)
                        withAnimation(.easeOut(duration: 0.12)) { visible = true }
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.10)) { visible = false }
                }
            }
            .onDisappear { showTask?.cancel() }
            .overlay(alignment: side == .leading ? .leading : .trailing) {
                if visible, !text.isEmpty {
                    TipBubble(text: text)
                        .alignmentGuide(side == .leading ? .leading : .trailing) { d in
                            side == .leading ? d[.trailing] + 8 : d[.leading] - 8
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
    }
}

/// Shared bubble rendering for hover tips.
struct TipBubble: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }
}

/// Brand mark sourced from the bundled logo.
///
/// NOTE: We deliberately do **not** use the SwiftPM-generated `Bundle.module`
/// here. Its accessor calls `fatalError` when the resource bundle can't be
/// located (e.g. inside a hand-assembled `.app`), which crashed the app at
/// launch. Instead we probe several candidate locations and degrade to a
/// system glyph, so a missing logo can never take the app down.
public enum Brand {
    private final class BundleToken {}

    private static let moduleBundle: Bundle? = {
        let names = ["Lumora_LumoraUI.bundle", "LumoraUI_LumoraUI.bundle"]
        var bases: [URL] = []
        if let r = Bundle.main.resourceURL { bases.append(r) }        // …/Contents/Resources
        bases.append(Bundle.main.bundleURL)                           // …/Contents
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent() {
            bases.append(exe)                                         // …/Contents/MacOS (swift run)
        }
        let tokenBundle = Bundle(for: BundleToken.self)
        bases.append(tokenBundle.bundleURL)
        if let r = tokenBundle.resourceURL { bases.append(r) }
        for base in bases {
            for name in names {
                if let b = Bundle(url: base.appendingPathComponent(name)) { return b }
            }
        }
        return nil
    }()

    public static var logo: Image {
        #if canImport(AppKit)
        if let img = nsLogo { return Image(nsImage: img) }
        #elseif canImport(UIKit)
        if let img = uiLogo { return Image(uiImage: img) }
        #endif
        if let b = moduleBundle { return Image("logo", bundle: b) }
        return Image(systemName: "book.closed.fill")
    }

    #if canImport(AppKit)
    public static var nsLogo: NSImage? {
        if let u = Bundle.main.url(forResource: "logo", withExtension: "jpeg"),
           let img = NSImage(contentsOf: u) { return img }
        if let u = moduleBundle?.url(forResource: "logo", withExtension: "jpeg"),
           let img = NSImage(contentsOf: u) { return img }
        return nil
    }
    #elseif canImport(UIKit)
    public static var uiLogo: UIImage? {
        if let u = Bundle.main.url(forResource: "logo", withExtension: "jpeg"),
           let img = UIImage(contentsOfFile: u.path) { return img }
        if let u = moduleBundle?.url(forResource: "logo", withExtension: "jpeg"),
           let img = UIImage(contentsOfFile: u.path) { return img }
        return nil
    }
    #endif
}

/// The logo rendered as a macOS-style rounded-square app icon (squircle).
public struct AppIconMark: View {
    public var size: CGFloat
    public init(size: CGFloat) { self.size = size }

    public var body: some View {
        Brand.logo
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
    }
}

/// iPhone-style circular **liquid-glass** tool button.
/// Frosted and highly translucent (≈70% see-through) with a single-colour
/// glyph in one of three depths: deep (active), mid (hover), light (idle).
public struct GlassCircleButton: View {
    public let symbol: String
    public var active: Bool
    public var size: CGFloat
    public var help: String?
    /// Stable per-button id used for the once-per-day hover tip.
    public var tipId: String?
    public let action: () -> Void
    @State private var hovered = false

    public init(symbol: String, active: Bool = false, size: CGFloat = 32,
                help: String? = nil, tipId: String? = nil,
                action: @escaping () -> Void) {
        self.symbol = symbol; self.active = active; self.size = size
        self.help = help; self.tipId = tipId ?? symbol; self.action = action
    }

    private var glyphColor: Color {
        if active { return .primary }
        return hovered ? .primary.opacity(0.75) : .secondary
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(glyphColor)
                .frame(width: size, height: size)
                .background {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .opacity(0.30)                       // ≈70% see-through
                        .overlay(
                            Circle().fill(Color.white.opacity(hovered ? 0.10 : 0.04))
                        )
                }
                .overlay(Circle().strokeBorder(Color.white.opacity(0.38), lineWidth: 0.6))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(hovered ? 0.14 : 0.08), radius: 5, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .hoverTipOnce(help ?? "", id: tipId ?? symbol)
    }
}
