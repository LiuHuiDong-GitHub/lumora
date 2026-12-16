import SwiftUI
import LumoraCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - 毛玻璃版式（Frosted glass layout）

/// 毛玻璃版式的四层结构（按产品给定的设计表）：
///
/// | 区域 | 背景 | 作用 |
/// |---|---|---|
/// | 软件最底层 Canvas | 浅灰蓝渐变 | 给毛玻璃层提供颜色与明暗变化 |
/// | PDF 页面 | 纯白 | 保持阅读体验 |
/// | 左侧栏 | 半透明毛玻璃 | 悬浮玻璃效果 |
/// | 顶部工具栏 | 超薄毛玻璃 | 轻盈的 macOS 风格 |
public extension Lumora {

    enum GlassCanvas {
        /// 浅灰蓝渐变的两端（顶亮底暗，左暖右冷），给玻璃层提供明暗变化。
        public static let topColor = Color(rgb: 240, 244, 249)     // #F0F4F9
        public static let midColor = Color(rgb: 231, 237, 245)     // #E7EDF5
        public static let bottomColor = Color(rgb: 213, 223, 235)  // #D5DFEB
        /// 冷色柔光（右下），避免整块底色太平。
        public static let coolGlow = Color(rgb: 198, 214, 235)

        public static let gradient = LinearGradient(
            stops: [
                .init(color: topColor, location: 0),
                .init(color: midColor, location: 0.55),
                .init(color: bottomColor, location: 1)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        /// 整窗底板用的照片（森林雾景，随 App 打包）。
        public static let backgroundImageName = "glass_background"

        /// 照片上盖的白雾强度：既要看得见雾林，又要保证文字可读、
        /// 页面纯白不被花底干扰。
        public static let veilOpacity: Double = 0.52

        /// 最底层画面：照片铺满整窗 + 白雾 + 极淡渐变（给毛玻璃层提供明暗）。
        @ViewBuilder
        public static var backdrop: some View {
            ZStack {
                if let image = swiftUIBackgroundImage {
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .overlay(Color.white.opacity(veilOpacity))
                        .overlay(gradient.opacity(0.35))
                } else {
                    gradient
                    RadialGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0)],
                                   center: .init(x: 0.22, y: 0.12),
                                   startRadius: 8, endRadius: 520)
                    RadialGradient(colors: [coolGlow.opacity(0.65), coolGlow.opacity(0)],
                                   center: .init(x: 0.86, y: 0.92),
                                   startRadius: 8, endRadius: 620)
                }
            }
            .clipped()
        }

        /// SwiftUI 用的底板照片。
        public static var swiftUIBackgroundImage: Image? {
            #if canImport(AppKit)
            return platformBackgroundImage.map { Image(nsImage: $0) }
            #elseif canImport(UIKit)
            return platformBackgroundImage.map { Image(uiImage: $0) }
            #else
            return nil
            #endif
        }

        #if canImport(AppKit)
        /// AppKit 用的底板照片（`Resources/glass_background.jpeg`）。
        public static var platformBackgroundImage: NSImage? {
            guard let url = Bundle.module.url(forResource: backgroundImageName, withExtension: "jpeg"),
                  let image = NSImage(contentsOf: url) else { return nil }
            return image
        }
        #endif
    }

    // MARK: PDF 画布底色（毛玻璃主题的阅读区）

    #if canImport(AppKit)

    /// PDFKit 会把背景画成不透明层（`clear` 无效），所以把「照片 + 白雾」
    /// 预渲染成图案色当阅读区底色：页面仍是纯白，页边就是同一张照片。
    public static func pdfBackgroundColor(size: CGSize) -> NSColor {
        guard size.width > 1, size.height > 1 else {
            return NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1)
        }
        let image = NSImage(size: size)
        image.lockFocus()
        if let photo = GlassCanvas.platformBackgroundImage, let ctx = NSGraphicsContext.current {
            // 等比铺满（aspect fill），与整窗底板一致。
            let target = CGRect(origin: .zero, size: size)
            let scale = max(size.width / photo.size.width, size.height / photo.size.height)
            let drawSize = CGSize(width: photo.size.width * scale, height: photo.size.height * scale)
            let drawRect = CGRect(x: (size.width - drawSize.width) / 2,
                                  y: (size.height - drawSize.height) / 2,
                                  width: drawSize.width, height: drawSize.height)
            photo.draw(in: drawRect)
            ctx.cgContext.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1,
                                               alpha: GlassCanvas.veilOpacity))
            ctx.cgContext.fill(target)
        } else if let ctx = NSGraphicsContext.current?.cgContext {
            let colors = [
                CGColor(srgbRed: 240/255, green: 244/255, blue: 249/255, alpha: 1),
                CGColor(srgbRed: 231/255, green: 237/255, blue: 245/255, alpha: 1),
                CGColor(srgbRed: 213/255, green: 223/255, blue: 235/255, alpha: 1)
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: [0, 0.55, 1]) {
                ctx.drawLinearGradient(gradient,
                                       start: CGPoint(x: 0, y: size.height),
                                       end: CGPoint(x: size.width, y: 0),
                                       options: [])
            }
        }
        image.unlockFocus()
        return NSColor(patternImage: image)
    }
    #endif

    // MARK: 玻璃层

    /// 两类毛玻璃层：左侧栏（半透明）与顶部工具栏（超薄）。
    enum GlassLayer {
        case sidebar
        case toolbar
    }

    /// 每层玻璃的参数（抽成数据，便于测试与统一调参）。
    struct GlassLayerSpec: Equatable {
        /// `Material` 名称：ultraThinMaterial / thinMaterial / regularMaterial
        public var materialName: String
        /// 叠加的白色薄雾（0…1），值越大越“实”。
        public var whiteTint: Double
        /// 是否画一条分隔细线（浮层边缘）。
        public var hairline: Bool
        /// 悬浮投影半径（0 = 不投影）。
        public var shadowRadius: CGFloat
    }

    static func glassSpec(_ layer: GlassLayer) -> GlassLayerSpec {
        switch layer {
        case .sidebar:
            // 半透明毛玻璃：比顶栏更实一点，带细线与投影 → 悬浮感。
            return GlassLayerSpec(materialName: "thinMaterial", whiteTint: 0.34,
                                  hairline: true, shadowRadius: 14)
        case .toolbar:
            // 超薄毛玻璃：最轻，只留一层薄雾与底部细线。
            return GlassLayerSpec(materialName: "ultraThinMaterial", whiteTint: 0.22,
                                  hairline: true, shadowRadius: 0)
        }
    }

    /// 把材质名变成 SwiftUI `Material`。
    static func material(named name: String) -> Material {
        switch name {
        case "ultraThinMaterial": return .ultraThinMaterial
        case "thinMaterial": return .thinMaterial
        case "regularMaterial": return .regularMaterial
        case "thickMaterial": return .thickMaterial
        default: return .ultraThinMaterial
        }
    }
}

// MARK: - 玻璃层视图

/// 左侧栏 / 顶部工具栏的背景玻璃层。
public struct GlassLayerBackground: View {
    private let layer: Lumora.GlassLayer

    public init(_ layer: Lumora.GlassLayer) { self.layer = layer }

    public var body: some View {
        let spec = Lumora.glassSpec(layer)
        ZStack {
            Rectangle().fill(Lumora.material(named: spec.materialName))
            // 一层极淡的白色薄雾，让玻璃在深色 PDF 页边也不发脏。
            Color.white.opacity(spec.whiteTint)
        }
        .overlay(alignment: layer == .sidebar ? .trailing : .bottom) {
            if spec.hairline {
                Rectangle()
                    .fill(Color.primary.opacity(layer == .sidebar ? 0.10 : 0.08))
                    .frame(width: layer == .sidebar ? 0.5 : nil,
                           height: layer == .sidebar ? nil : 0.5)
            }
        }
        .compositingGroup()
        .shadow(color: .black.opacity(spec.shadowRadius > 0 ? 0.07 : 0),
                radius: spec.shadowRadius,
                x: layer == .sidebar ? 2 : 0,
                y: layer == .sidebar ? 2 : 0)
    }
}
