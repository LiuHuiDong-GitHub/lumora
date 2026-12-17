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
/// | 软件最底层 Canvas | 纯毛玻璃板（代码生成） | 给毛玻璃层提供颜色与明暗变化 |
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

        /// 最底层画面：一张**纯代码生成**的毛玻璃板（不再使用照片底板）。
        /// 所有观感参数集中在 `GlassBackdrop` 里，改那一处就能整体调风格。
        @ViewBuilder
        public static var backdrop: some View {
            GlassBackdrop.view
        }
    }

    // MARK: PDF 画布底色（毛玻璃主题的阅读区）

    #if canImport(AppKit)

    /// PDFKit 会把背景画成不透明层（`clear` 无效），所以把毛玻璃板预渲染成
    /// 图案色当阅读区底色：页面仍是纯白，页边就是同一块玻璃。
    public static func pdfBackgroundColor(size: CGSize) -> NSColor {
        guard size.width > 1, size.height > 1 else {
            return NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1)
        }
        return NSColor(patternImage: GlassBackdrop.image(size: size))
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

// MARK: - 纯毛玻璃板（代码生成，参数化）

/// 整窗最底层的「毛玻璃板」——**不再依赖任何照片**，全部由代码画出来：
///
/// ```
/// ① 基础渐变     浅灰蓝，顶亮底暗 → 玻璃后面有光在渗
/// ② 左上受光     大半径白色柔光，模拟玻璃背后的光源
/// ③ 右下冷光     冷蓝柔光，避免整块底色发平
/// ④ 斜向光带     极淡的反光条，玻璃质感的关键
/// ⑤ 磨砂颗粒     确定性噪声平铺，去掉照片后靠它给出「磨砂」的细腻感
/// ⑥ 边缘暗角     四周轻微压暗，让浮层（侧栏/顶栏）浮起来
/// ```
///
/// 观感全部由下面的常量控制，SwiftUI（窗口底板）与 Core Graphics
/// （PDFKit 的图案底色）共用同一组数值，两边永远一致。
public enum GlassBackdrop {

    // MARK: ① 基础渐变

    /// 顶部颜色（最亮）。
    public static let topColor = (r: 243.0, g: 247.0, b: 252.0)
    /// 中部颜色。
    public static let midColor = (r: 231.0, g: 239.0, b: 247.0)
    /// 底部颜色（最暗）。
    public static let bottomColor = (r: 203.0, g: 216.0, b: 232.0)
    /// 中部停靠位置（0…1，沿左上 → 右下）。
    public static let midLocation: Double = 0.55

    // MARK: ② 左上受光

    public static let sheenColor = (r: 255.0, g: 255.0, b: 255.0)
    /// 受光中心（0…1，视口相对坐标）。
    public static let sheenCenter = (x: 0.18, y: 0.08)
    public static let sheenInnerRadius: CGFloat = 4
    /// 外半径（以 1000pt 视口为基准，实际按 min(宽,高)/1000 缩放）。
    public static let sheenOuterRadius: CGFloat = 460
    public static let sheenOpacity: Double = 0.55

    // MARK: ③ 右下冷光

    public static let coolColor = (r: 186.0, g: 206.0, b: 232.0)
    public static let coolCenter = (x: 0.88, y: 0.94)
    public static let coolInnerRadius: CGFloat = 4
    public static let coolOuterRadius: CGFloat = 660
    public static let coolOpacity: Double = 0.42

    // MARK: ④ 斜向光带

    /// 光带中心位置（0…1）与宽度（0…1，相对视口对角线方向）。
    public static let streakCenter: Double = 0.34
    public static let streakWidth: Double = 0.20
    public static let streakOpacity: Double = 0.16
    public static let streakColor = (r: 255.0, g: 255.0, b: 255.0)

    // MARK: ⑤ 磨砂颗粒

    /// 噪声贴图的边长（像素）。
    public static let grainTileEdge: CGFloat = 128
    /// 平铺到界面上的边长（pt）。越小颗粒越细。
    public static let grainTilePoints: CGFloat = 72
    /// 颗粒强度（0…1）。太大就成噪点渣了。
    public static let grainOpacity: Double = 0.055
    /// 固定随机种子：每次启动的颗粒完全一致（截图对比、测试都稳定）。
    public static let grainSeed: UInt64 = 0x5EED_1CE5

    // MARK: ⑥ 边缘暗角

    public static let vignetteColor = (r: 66.0, g: 84.0, b: 110.0)
    public static let vignetteInnerRadius: CGFloat = 260
    public static let vignetteOuterRadius: CGFloat = 980
    public static let vignetteOpacity: Double = 0.07

    // MARK: - SwiftUI 视图

    public static var view: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width, proxy.size.height) / 1000
            let maxEdge = max(proxy.size.width, proxy.size.height)
            ZStack {
                // ① 基础渐变
                LinearGradient(
                    stops: [
                        .init(color: color(topColor), location: 0),
                        .init(color: color(midColor), location: midLocation),
                        .init(color: color(bottomColor), location: 1)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                // ② 左上受光
                RadialGradient(
                    colors: [color(sheenColor).opacity(sheenOpacity),
                             color(sheenColor).opacity(0)],
                    center: UnitPoint(x: sheenCenter.x, y: sheenCenter.y),
                    startRadius: sheenInnerRadius * scale,
                    endRadius: sheenOuterRadius * max(scale, 0.001)
                )
                // ③ 右下冷光
                RadialGradient(
                    colors: [color(coolColor).opacity(coolOpacity),
                             color(coolColor).opacity(0)],
                    center: UnitPoint(x: coolCenter.x, y: coolCenter.y),
                    startRadius: coolInnerRadius * scale,
                    endRadius: coolOuterRadius * max(scale, 0.001)
                )
                // ④ 斜向光带
                LinearGradient(
                    stops: [
                        .init(color: color(streakColor).opacity(0), location: 0),
                        .init(color: color(streakColor).opacity(streakOpacity),
                              location: max(0, streakCenter - streakWidth)),
                        .init(color: color(streakColor).opacity(streakOpacity * 0.35),
                              location: min(1, streakCenter + streakWidth)),
                        .init(color: color(streakColor).opacity(0), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                // ⑤ 磨砂颗粒（确定性噪声贴图平铺）
                Rectangle()
                    .fill(ImagePaint(image: grainImage, scale: grainTileEdge / grainTilePoints))
                    .opacity(grainOpacity)
                    .blendMode(.overlay)
                // ⑥ 边缘暗角
                RadialGradient(
                    colors: [color(vignetteColor).opacity(0),
                             color(vignetteColor).opacity(vignetteOpacity)],
                    center: .center,
                    startRadius: vignetteInnerRadius * max(scale, 0.001),
                    endRadius: max(vignetteOuterRadius * max(scale, 0.001), maxEdge * 0.75)
                )
            }
            .clipped()
        }
    }

    static func color(_ rgb: (r: Double, g: Double, b: Double)) -> Color {
        Color(rgb: rgb.r, rgb.g, rgb.b)
    }

    // MARK: - 噪声贴图（确定性）

    #if canImport(AppKit)
    /// 128×128 的灰色噪声贴图；用固定种子生成，保证每次启动完全一致。
    public static var grainTile: NSImage { GrainTileCache.shared.image }

    static var grainImage: Image {
        #if canImport(AppKit)
        return Image(nsImage: grainTile)
        #else
        return Image(systemName: "square.fill")
        #endif
    }

    final class GrainTileCache {
        static let shared = GrainTileCache()
        lazy var image: NSImage = makeGrainTile()
    }

    /// 生成噪声：中点灰度 128，围绕它上下抖动，平铺后只呈现细腻的磨砂感。
    static func makeGrainTile() -> NSImage {
        let edge = Int(grainTileEdge)
        var pixels = [UInt8](repeating: 0, count: edge * edge * 4)
        var state = grainSeed
        for i in 0..<(edge * edge) {
            // xorshift64：够快，且完全可复现
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            let v = UInt8(state & 0xFF)
            let idx = i * 4
            pixels[idx] = v
            pixels[idx + 1] = v
            pixels[idx + 2] = v
            pixels[idx + 3] = 255
        }
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        if let provider = CGDataProvider(data: Data(pixels) as CFData),
           let cg = CGImage(width: edge, height: edge, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: edge * 4, space: space, bitmapInfo: info,
                            provider: provider, decode: nil, shouldInterpolate: false,
                            intent: .defaultIntent) {
            return NSImage(cgImage: cg, size: NSSize(width: grainTilePoints, height: grainTilePoints))
        }
        return NSImage(size: NSSize(width: grainTilePoints, height: grainTilePoints))
    }

    // MARK: - Core Graphics 渲染（PDFKit 图案底色）

    /// 把同一块毛玻璃板画成一张位图；`pdfBackgroundColor(size:)` 用它当图案色。
    public static func image(size: CGSize) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        if let ctx = NSGraphicsContext.current?.cgContext {
            draw(in: ctx, size: size)
        }
        image.unlockFocus()
        return image
    }

    /// 与 SwiftUI 版本一一对应的 Core Graphics 画法。
    public static func draw(in ctx: CGContext, size: CGSize) {
        let w = size.width, h = size.height
        guard w > 1, h > 1 else { return }
        let scale = min(w, h) / 1000.0
        let maxEdge = max(w, h)

        // ① 基础渐变（左上 → 右下）
        let colors = [cg(topColor), cg(midColor), cg(bottomColor)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors,
                                     locations: [0, CGFloat(midLocation), 1]) {
            ctx.saveGState()
            ctx.drawLinearGradient(gradient,
                                   start: CGPoint(x: 0, y: h),
                                   end: CGPoint(x: w, y: 0),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            ctx.restoreGState()
        }

        // ② 左上受光 + ③ 右下冷光
        drawRadial(in: ctx, size: size,
                   center: CGPoint(x: sheenCenter.x * w, y: (1 - sheenCenter.y) * h),
                   inner: sheenInnerRadius * scale,
                   outer: sheenOuterRadius * max(scale, 0.001),
                   color: sheenColor, opacity: sheenOpacity)
        drawRadial(in: ctx, size: size,
                   center: CGPoint(x: coolCenter.x * w, y: (1 - coolCenter.y) * h),
                   inner: coolInnerRadius * scale,
                   outer: coolOuterRadius * max(scale, 0.001),
                   color: coolColor, opacity: coolOpacity)

        // ④ 斜向光带
        let band = [cg(streakColor, alpha: 0),
                    cg(streakColor, alpha: streakOpacity),
                    cg(streakColor, alpha: streakOpacity * 0.35),
                    cg(streakColor, alpha: 0)] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: band,
                                     locations: [0,
                                                 CGFloat(max(0, streakCenter - streakWidth)),
                                                 CGFloat(min(1, streakCenter + streakWidth)),
                                                 1]) {
            ctx.saveGState()
            ctx.drawLinearGradient(gradient,
                                   start: CGPoint(x: 0, y: h),
                                   end: CGPoint(x: 0, y: 0),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            ctx.restoreGState()
        }

        // ⑤ 磨砂颗粒（平铺）
        if let tile = grainTile.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.saveGState()
            ctx.setAlpha(CGFloat(grainOpacity))
            ctx.setBlendMode(.overlay)
            var y = 0.0
            while y < h {
                var x = 0.0
                while x < w {
                    ctx.draw(tile, in: CGRect(x: x, y: y, width: grainTilePoints, height: grainTilePoints))
                    x += grainTilePoints
                }
                y += grainTilePoints
            }
            ctx.restoreGState()
        }

        // ⑥ 边缘暗角
        drawRadial(in: ctx, size: size,
                   center: CGPoint(x: w / 2, y: h / 2),
                   inner: vignetteInnerRadius * max(scale, 0.001),
                   outer: max(vignetteOuterRadius * max(scale, 0.001), maxEdge * 0.75),
                   color: vignetteColor, opacity: vignetteOpacity)
    }

    private static func drawRadial(in ctx: CGContext, size: CGSize,
                                   center: CGPoint, inner: CGFloat, outer: CGFloat,
                                   color rgb: (r: Double, g: Double, b: Double),
                                   opacity: Double) {
        let colors = [cg(rgb, alpha: opacity), cg(rgb, alpha: 0)] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors, locations: [0, 1]) else { return }
        ctx.saveGState()
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: inner,
                               endCenter: center, endRadius: max(outer, inner + 1),
                               options: [])
        ctx.restoreGState()
    }

    private static func cg(_ rgb: (r: Double, g: Double, b: Double), alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: rgb.r / 255, green: rgb.g / 255, blue: rgb.b / 255, alpha: alpha)
    }
    #endif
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
