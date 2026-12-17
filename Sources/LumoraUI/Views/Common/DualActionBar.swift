import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

/// 紧跟在选区 / 笔迹后面的双按钮小条（Ask GPT · write notes）。
///
/// 选区快捷条与笔迹气泡**共用这一份实现**：同一个圆角、同一套字号、
/// 同一条分隔线，避免两处样式各写一套后慢慢走偏。
///
/// 尺寸按产品要求收紧过：
/// - 内层左右 padding 8 → 4（减半）
/// - 内层上下 padding 3 → 2（减 1/3）
/// - 外框左右 padding 6 → 3、上下 padding 5 → 3
public struct DualActionBar: View {
    public struct Item {
        public let title: String
        public let action: () -> Void
        public init(title: String, action: @escaping () -> Void) {
            self.title = title
            self.action = action
        }
    }

    private let leading: Item
    private let trailing: Item

    public init(leading: Item, trailing: Item) {
        self.leading = leading
        self.trailing = trailing
    }

    public var body: some View {
        HStack(spacing: 2) {
            segment(leading)
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 0.5, height: 15)
            segment(trailing)
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
    }

    private func segment(_ item: Item) -> some View {
        Button(action: item.action) {
            Text(item.title)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(DualActionSegmentStyle())
    }
}

/// 悬停浅色底、按下更深一档 —— 与系统菜单项的手感一致。
private struct DualActionSegmentStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.accentColor.opacity(configuration.isPressed ? 0.18 : 0.0001))
            )
            #if canImport(AppKit)
            .onHover { inside in
                if inside { NSCursor.pointingHand.set() }
            }
            #endif
    }
}
