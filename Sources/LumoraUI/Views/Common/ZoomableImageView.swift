import SwiftUI
import LumoraCore
#if canImport(AppKit)
import AppKit
#endif

/// 照片显示区：默认「铺满整个显示区」，并且可以手势查看细节。
///
/// - 触摸板双指捏合 → 缩放（最小回到铺满状态，最大 8 倍）
/// - 缩放后拖拽 → 平移查看
/// - 双击 → 恢复默认（铺满 + 居中）
///
/// 缩放/平移走的是 SwiftUI 的 GPU 合成层（`CALayer.transform`），
/// 不会每帧重绘位图，所以把一张大图放大到 4 倍再拖动也不掉帧。
public struct ZoomableImageView: View {

    public let image: PlatformImage
    @Binding public var scale: CGFloat
    @Binding public var offset: CGSize

    /// 双指捏合过程中的瞬时倍率（不写回状态，结束时才落定）。
    @GestureState private var magnification: CGFloat = 1
    /// 拖拽过程中的瞬时位移。
    @GestureState private var dragTranslation: CGSize = .zero

    /// 1 倍 = 刚好铺满显示区，所以下限就是 1（再小就露背景了）。
    private static let minScale: CGFloat = 1
    private static let maxScale: CGFloat = 8

    public init(image: PlatformImage,
                scale: Binding<CGFloat>,
                offset: Binding<CGSize>) {
        self.image = image
        self._scale = scale
        self._offset = offset
    }

    private var effectiveScale: CGFloat {
        min(max(scale * magnification, Self.minScale), Self.maxScale)
    }

    public var body: some View {
        ZStack {
            Image(platform: image)
                .resizable()
                // fill = 铺满显示区（会裁掉超出部分，用户可以缩小查看全貌）。
                .aspectRatio(contentMode: .fill)
                .scaleEffect(x: effectiveScale, y: effectiveScale, anchor: .center)
                .offset(CGSize(width: offset.width + dragTranslation.width,
                               height: offset.height + dragTranslation.height))
                .contentShape(Rectangle())
                .gesture(
                    MagnificationGesture()
                        .updating($magnification) { value, state, _ in state = value }
                        .onEnded { value in
                            withAnimation(.easeOut(duration: 0.18)) {
                                scale = min(max(scale * value, Self.minScale), Self.maxScale)
                                if scale <= Self.minScale { offset = .zero }
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .updating($dragTranslation) { value, state, _ in
                            state = value.translation
                        }
                        .onEnded { value in
                            // 没放大时拖动没有意义，别让图片被拖飞。
                            guard effectiveScale > Self.minScale else { return }
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                offset = CGSize(width: offset.width + value.translation.width,
                                                height: offset.height + value.translation.height)
                            }
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        scale = Self.minScale
                        offset = .zero
                    }
                }
        }
        .clipped()
    }
}
