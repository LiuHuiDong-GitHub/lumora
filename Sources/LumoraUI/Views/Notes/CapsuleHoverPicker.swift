import SwiftUI

/// 胶囊分段选择器：中间那颗胶囊跟着鼠标悬浮滑过去（弹性过渡），而不是
/// 点到哪突然跳到哪。悬浮停留极短时间即切换内容层，点击仍作为兜底。
public struct CapsuleHoverPicker<Item: Hashable>: View {
    private let items: [Item]
    private let title: (Item) -> String
    @Binding private var selection: Item
    /// 悬浮多久后真正切换内容（秒）；足够短，体感是“跟着鼠标走”。
    private let hoverDelay: Double

    @State private var hovered: Item?
    @State private var hoverTask: Task<Void, Never>?
    @Namespace private var thumb

    private var spring: Animation { .interpolatingSpring(stiffness: 300, damping: 26) }

    public init(items: [Item],
                selection: Binding<Item>,
                hoverDelay: Double = 0.1,
                title: @escaping (Item) -> String) {
        self.items = items
        self._selection = selection
        self.hoverDelay = hoverDelay
        self.title = title
    }

    /// `hoverDelay == 0` ⇒ 内容层跟随鼠标同步切换（笔记面板就用这个模式）。
    public static func switchesImmediately(hoverDelay: Double) -> Bool { hoverDelay <= 0 }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                segment(item)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07)))
        .animation(spring, value: activeIndex)
        .onHover { inside in
            if !inside {
                hoverTask?.cancel()
                withAnimation(spring) { hovered = nil }
            }
        }
    }

    private var active: Item { hovered ?? selection }
    private var activeIndex: Int { items.firstIndex(of: active) ?? 0 }

    private func segment(_ item: Item) -> some View {
        let isActive = active == item
        return Text(title(item))
            .font(.system(size: 13, weight: isActive ? .semibold : .regular))
            .foregroundStyle(isActive ? Color.primary : Color.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background {
                if isActive {
                    Capsule()
                        .fill(.background)
                        .shadow(color: .black.opacity(0.14), radius: 4, y: 1)
                        .matchedGeometryEffect(id: "capsule.thumb", in: thumb)
                }
            }
            .contentShape(Capsule())
            .onHover { inside in
                guard inside else { return }
                withAnimation(spring) { hovered = item }
                // 悬浮滑过即切换，不用点击。`hoverDelay == 0` 时同步切换，
                // 内容层与胶囊完全跟随鼠标（笔记面板用的就是这个模式）。
                hoverTask?.cancel()
                guard !Self.switchesImmediately(hoverDelay: hoverDelay) else {
                    if selection != item { selection = item }
                    return
                }
                hoverTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(hoverDelay * 1_000_000_000))
                    guard !Task.isCancelled, hovered == item else { return }
                    if selection != item { selection = item }
                }
            }
            .onTapGesture { selection = item }
            .accessibilityAddTraits(selection == item ? [.isSelected, .isButton] : .isButton)
    }
}
