import SwiftUI
import LumoraCore

/// A round, glass-bordered icon button used across the chrome.
public struct GlassIconButton: View {
    let symbol: String
    var active: Bool = false
    var size: CGFloat = 32
    var help: String? = nil
    let action: () -> Void

    @State private var hovered = false

    public init(symbol: String, active: Bool = false, size: CGFloat = 32,
                help: String? = nil, action: @escaping () -> Void) {
        self.symbol = symbol; self.active = active; self.size = size
        self.help = help; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.secondary)
                .frame(width: size, height: size)
                .background {
                    RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                        .fill(active ? Lumora.Palette.accent : Color.primary.opacity(hovered ? 0.10 : 0.05))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .pointerHelp(help ?? "")
    }
}

/// Small pill used for the current page / zoom readout.
public struct InfoPill: View {
    let text: String
    public init(text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(Lumora.Typo.captionBold)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.06)))
    }
}

/// A frosted card surface with a hairline border + soft shadow.
struct GlassCard<Content: View>: View {
    var radius: CGFloat = Lumora.Metric.cardRadius
    @ViewBuilder var content: Content

    var body: some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06))
            )
            .shadow(color: .black.opacity(0.14), radius: 22, y: 8)
    }
}

/// A left-aligned section title used in the sidebar.
struct SidebarSectionTitle: View {
    let title: String
    var body: some View {
        Text(title)
            .font(Lumora.Typo.captionBold)
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Friendly empty state.
public struct EmptyHint: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    public init(symbol: String, title: String, subtitle: String? = nil) {
        self.symbol = symbol; self.title = title; self.subtitle = subtitle
    }
    public var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(Lumora.Typo.callout)
                .foregroundStyle(.secondary)
            if let subtitle {
                Text(subtitle)
                    .font(Lumora.Typo.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 18)
    }
}
