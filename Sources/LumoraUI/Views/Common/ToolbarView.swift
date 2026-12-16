import SwiftUI
import LumoraCore

/// Floating bottom-right tool rail.
/// Three independent iPhone-style **circular liquid-glass** buttons (ink, text,
/// eraser) — no shared container and no settings button.
///
/// **Right-click** a tool to configure it:
/// - ink: red / green / blue stroke colour
/// - text: black / blue / red / white colour + a slider for the fixed size
/// Both choices are remembered for the next time the tool is used.
public struct ToolbarView: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared

    /// Which tool's configuration popover is open (nil = none).
    @State private var configTool: ActiveTool?

    /// Whether the 3 tool buttons are collapsed. Only the chevron toggle stays.
    @State private var toolsCollapsed = false

    public init() {}

    /// Ink: red / green / blue only.
    private let inkColors = ["#FF3B30", "#34C759", "#007AFF"]
    /// Text: black / blue / red / white.
    private let textColors = ["#000000", "#007AFF", "#FF3B30", "#FFFFFF"]
    private let toolOrder: [ActiveTool] = [.draw, .text, .eraser]

    public var body: some View {
        VStack(spacing: 9) {
            if !toolsCollapsed {
                ForEach(toolOrder) { tool in
                    toolButton(tool)
                }
            }
            collapseToggle
        }
        .animation(.snappy(duration: 0.26), value: toolsCollapsed)
    }

    private var collapseToggle: some View {
        Button {
            withAnimation(.snappy(duration: 0.26)) { toolsCollapsed.toggle() }
        } label: {
            Image(systemName: toolsCollapsed ? "chevron.up" : "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverTipOnce(toolsCollapsed ? l10n.t("展开工具") : l10n.t("收起工具"),
                      id: "toolbar.collapse")
    }

    @ViewBuilder private func toolButton(_ tool: ActiveTool) -> some View {
        if tool.hasConfigPanel {
            GlassCircleButton(symbol: tool.symbolName,
                              active: reader.activeTool == tool,
                              size: 32,
                              help: "\(l10n.t(tool.label)) · \(l10n.t("Esc 键退出"))",
                              tipId: "tool.\(tool.rawValue)") {
                withAnimation(.snappy) { reader.tapTool(tool) }
            }
            .overlay(RightClickCatcher { openConfig(tool) })
            .popover(isPresented: popoverBinding(for: tool), arrowEdge: .leading) {
                configPanel(for: tool)
            }
        } else {
            GlassCircleButton(symbol: tool.symbolName,
                              active: reader.activeTool == tool,
                              size: 32,
                              help: "\(l10n.t(tool.label)) · \(l10n.t("Esc 键退出"))",
                              tipId: "tool.\(tool.rawValue)") {
                withAnimation(.snappy) { reader.tapTool(tool) }
            }
        }
    }

    private func openConfig(_ tool: ActiveTool) {
        guard tool.hasConfigPanel else { return }
        withAnimation(.snappy) { configTool = tool }
    }

    private func popoverBinding(for tool: ActiveTool) -> Binding<Bool> {
        Binding(
            get: { configTool == tool },
            set: { if !$0 { configTool = nil } }
        )
    }

    // MARK: Configuration panels

    @ViewBuilder private func configPanel(for tool: ActiveTool) -> some View {
        switch tool {
        case .draw:
            VStack(alignment: .leading, spacing: 12) {
                panelTitle(l10n.t("笔迹颜色"))
                swatchRow(colors: inkColors, selected: reader.drawColorHex) { hex in
                    reader.drawColorHex = hex
                }
            }
            .padding(14)

        case .text:
            VStack(alignment: .leading, spacing: 12) {
                panelTitle(l10n.t("文字颜色"))
                swatchRow(colors: textColors, selected: reader.textColorHex) { hex in
                    reader.textColorHex = hex
                }
                Divider()
                panelTitle("\(l10n.t("文字大小")) · \(Int(reader.textSize)) pt")
                Slider(value: Binding(get: { reader.textSize },
                                      set: { reader.textSize = $0 }),
                       in: 10...40, step: 1)
                    .frame(width: 200)
                HStack(spacing: 8) {
                    ForEach([12.0, 16.0, 20.0, 28.0], id: \.self) { preset in
                        Button {
                            reader.textSize = preset
                        } label: {
                            Text("\(Int(preset))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Int(reader.textSize) == Int(preset)
                                                 ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
            .padding(14)
            .frame(width: 240)

        case .eraser:
            // The eraser has no configuration; its old “全部收起” entry was
            // removed, so this branch is never presented (`hasConfigPanel`).
            EmptyView()

        case .none:
            EmptyView()
        }
    }

    private func panelTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
    }

    private func swatchRow(colors: [String], selected: String,
                           pick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 10) {
            ForEach(colors, id: \.self) { hex in
                Button {
                    pick(hex)
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 22, height: 22)
                        .overlay(
                            Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.8)
                        )
                        .overlay {
                            if selected == hex {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(contrast(hex))
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .pointerHelp(colorName(hex))
            }
        }
    }

    /// Check-mark colour that stays readable on any swatch.
    private func contrast(_ hex: String) -> Color {
        hex.uppercased() == "#FFFFFF" ? .black : .white
    }

    private func colorName(_ hex: String) -> String {
        switch hex.uppercased() {
        case "#FF3B30": return l10n.t("红色")
        case "#34C759": return l10n.t("绿色")
        case "#007AFF": return l10n.t("蓝色")
        case "#000000": return l10n.t("黑色")
        case "#FFFFFF": return l10n.t("白色")
        default: return hex
        }
    }
}
