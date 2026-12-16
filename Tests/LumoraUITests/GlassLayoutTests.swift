import XCTest
import SwiftUI
import AppKit
@testable import LumoraUI
@testable import LumoraCore

/// 毛玻璃版式（按设计表逐层验收）：
/// 底层 Canvas 浅灰蓝渐变 → PDF 页面纯白 → 左侧栏半透明毛玻璃 → 顶部工具栏超薄毛玻璃。
@MainActor
final class GlassLayoutTests: XCTestCase {

    private struct Bitmap {
        let p: [UInt8]; let w: Int; let h: Int
        func rgb(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let i = (y * w + x) * 4
            return (Int(p[i]), Int(p[i + 1]), Int(p[i + 2]))
        }
        func lum(_ x: Int, _ y: Int) -> Int {
            let c = rgb(x, y)
            return (c.r + c.g + c.b) / 3
        }
        /// 一块区域的平均颜色与平均亮度。
        func average(_ box: CGRect) -> (r: Double, g: Double, b: Double, lum: Double) {
            var r = 0.0, g = 0.0, b = 0.0, n = 0.0
            for y in Int(box.minY)..<Int(box.maxY) where y >= 0 && y < h {
                for x in Int(box.minX)..<Int(box.maxX) where x >= 0 && x < w {
                    let c = rgb(x, y)
                    r += Double(c.r); g += Double(c.g); b += Double(c.b); n += 1
                }
            }
            guard n > 0 else { return (0, 0, 0, 0) }
            return (r / n, g / n, b / n, (r + g + b) / (3 * n))
        }
    }

    private func render<V: View>(_ view: V, size: CGSize) throws -> Bitmap {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.08))

        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let w = rep.pixelsWide, h = rep.pixelsHigh
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(try XCTUnwrap(rep.cgImage), in: CGRect(x: 0, y: 0, width: w, height: h))
        window.orderOut(nil)
        return Bitmap(p: pixels, w: w, h: h)
    }

    /// 各层叠在一起的「整窗」版式，用于逐区域取证。
    private func layout(page: Bool = true) -> some View {
        ZStack {
            Lumora.GlassCanvas.backdrop
            HStack(spacing: 0) {
                GlassLayerBackground(.sidebar).frame(width: 120)
                ZStack {
                    if page {
                        // PDF 页面：纯白纸张
                        Color.white
                            .frame(width: 300, height: 380)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: 0) {
                GlassLayerBackground(.toolbar).frame(height: 24)
                Spacer()
            }
        }
    }

    // MARK: 底层 Canvas：浅灰蓝渐变

    func testCanvasBackdropUsesTheGlassPhotoAndStaysReadable() throws {
        XCTAssertNotNil(Lumora.GlassCanvas.platformBackgroundImage,
                        "毛玻璃底板照片应随 App 打包（Resources/glass_background.jpeg）")

        let size = CGSize(width: 320, height: 240)
        let bm = try render(Lumora.GlassCanvas.backdrop, size: size)

        // 四块区域：照片铺满整窗 → 不同区域颜色必然不同（不是一块纯色/渐变灰）。
        let boxes = [CGRect(x: 8, y: 8, width: 60, height: 30),
                     CGRect(x: 240, y: 8, width: 60, height: 30),
                     CGRect(x: 8, y: 190, width: 60, height: 30),
                     CGRect(x: 240, y: 190, width: 60, height: 30)]
        let samples = boxes.map { bm.average($0) }
        let lums = samples.map(\.lum)
        let spread = (lums.max() ?? 0) - (lums.min() ?? 0)
        XCTAssertGreaterThan(spread, 4, "底板应能看出照片的明暗层次（实测跨度 \(Int(spread))）")

        let tints = Set(samples.map { Int($0.b) - Int($0.r) })
        XCTAssertGreaterThan(tints.count, 1, "底板应有真实的色彩层次（照片），而不是单一底色")

        // 白雾之后整体要够亮、够柔和，文字才压得住。
        let mean = lums.reduce(0, +) / Double(lums.count)
        XCTAssertGreaterThan(mean, 150, "白雾后应偏亮（实测平均亮度 \(Int(mean))）")
        XCTAssertLessThan(mean, 240, "不能糊成纯白，否则看不出玻璃后面是照片")
    }

    // MARK: PDF 页面：纯白

    func testPDFPageStaysPureWhiteOnGlassCanvas() throws {
        let bm = try render(layout(), size: CGSize(width: 460, height: 420))
        // 页面居中偏右（侧栏 120pt 之后的可视区中央）
        // 侧栏 120pt（240px）+ 投影，采样放在页面中心区域，避开投影。
        let pageArea = bm.average(CGRect(x: 580, y: 320, width: 120, height: 120))
        XCTAssertGreaterThan(pageArea.r, 252, "页面必须是纯白，保证阅读体验（实测 R=\(Int(pageArea.r))）")
        XCTAssertGreaterThan(pageArea.g, 252)
        XCTAssertGreaterThan(pageArea.b, 252)
    }

    // MARK: 左侧栏：半透明毛玻璃

    func testSidebarIsTranslucentFrostedGlass() throws {
        let bm = try render(layout(page: false), size: CGSize(width: 460, height: 420))

        let sidebar = bm.average(CGRect(x: 10, y: 200, width: 90, height: 120))
        let canvas = bm.average(CGRect(x: 220, y: 200, width: 90, height: 120))

        // 半透明玻璃：能看见底下的照片（不是一块死白），但明显被磨过。
        XCTAssertLessThan(sidebar.lum, 250, "侧栏不能变成纯白实底")
        XCTAssertGreaterThan(sidebar.lum, 150, "花底之上仍要保持可读的亮度")
        // 与相邻画布是可分辨的两层（玻璃盖在上面）。
        let delta = abs(sidebar.lum - canvas.lum) + abs(sidebar.b - canvas.b)
        XCTAssertGreaterThan(delta, 0.8,
                             "侧栏与画布应是可分辨的两层（Δ\(String(format: "%.1f", delta))）")
        // 侧栏内部的明暗起伏应小于画布（玻璃把照片糊平了）。
        let sidebarSpread = spread(bm, CGRect(x: 10, y: 60, width: 90, height: 60),
                                        CGRect(x: 10, y: 320, width: 90, height: 60))
        let canvasSpread = spread(bm, CGRect(x: 220, y: 60, width: 90, height: 60),
                                       CGRect(x: 220, y: 320, width: 90, height: 60))
        XCTAssertLessThanOrEqual(sidebarSpread, canvasSpread + 1.0,
                                 "玻璃应把底下的照片糊平（侧栏起伏 \(Int(sidebarSpread)) ≤ 画布 \(Int(canvasSpread)))")
    }

    // MARK: 顶部工具栏：超薄毛玻璃

    func testToolbarIsUltraThinGlassWithHairline() throws {
        let bm = try render(layout(page: false), size: CGSize(width: 460, height: 420))

        let toolbar = bm.average(CGRect(x: 160, y: 6, width: 120, height: 14))
        XCTAssertLessThan(toolbar.lum, 250, "超薄玻璃不能是纯白")
        XCTAssertGreaterThan(toolbar.lum, 150, "超薄玻璃仍应是浅色轻雾，图标要看得清")

        // 浮动层边界：工具栏底部有一条更暗的细线。
        var darkest = 255
        for y in 0..<52 {   // 24pt @2x ≈ 48px
            darkest = min(darkest, Int(bm.average(CGRect(x: 160, y: y, width: 120, height: 1)).lum))
        }
        let body = Int(bm.average(CGRect(x: 160, y: 8, width: 120, height: 16)).lum)
        XCTAssertLessThan(darkest, body - 1,
                          "顶栏底部应有细线分隔（最暗行 \(darkest) vs 玻璃本体 \(body)）")
    }

    /// 两块区域的亮度差（用来判断玻璃是否把底图糊平了）。
    private func spread(_ bm: Bitmap, _ a: CGRect, _ b: CGRect) -> Double {
        abs(bm.average(a).lum - bm.average(b).lum)
    }

    // MARK: 规格与设计表一致

    func testGlassLayerSpecsMatchTheDesignTable() {
        let sidebar = Lumora.glassSpec(.sidebar)
        XCTAssertEqual(sidebar.materialName, "thinMaterial")
        XCTAssertEqual(sidebar.whiteTint, 0.34, accuracy: 0.001)
        XCTAssertTrue(sidebar.hairline)
        XCTAssertGreaterThan(sidebar.shadowRadius, 0, "侧栏要有悬浮投影")

        let toolbar = Lumora.glassSpec(.toolbar)
        XCTAssertEqual(toolbar.materialName, "ultraThinMaterial", "顶栏是「超薄」毛玻璃")
        XCTAssertLessThan(toolbar.whiteTint, sidebar.whiteTint, "顶栏应比侧栏更薄")
        XCTAssertGreaterThanOrEqual(toolbar.whiteTint, 0.15,
                                    "花底之上要有足够白雾，顶栏图标才看得清")
        XCTAssertEqual(toolbar.shadowRadius, 0, "顶栏贴在窗口顶部，不需要悬浮投影")
    }

    /// PDFView 只接受纯色/图案，所以阅读区底色用「渐变图案色」：
    /// 页面保持纯白，页面周围是浅灰蓝渐变。
    func testPDFSurfaceBackgroundUsesPhotoAndStaysLight() throws {
        let color = Lumora.pdfBackgroundColor(size: CGSize(width: 400, height: 300))
        let image = try XCTUnwrap(color.patternImage)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        let w = rep.pixelsWide, h = rep.pixelsHigh
        func sample(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return (0, 0, 0) }
            return (c.redComponent * 255, c.greenComponent * 255, c.blueComponent * 255)
        }
        let top = sample(w / 2, 2)
        let bottom = sample(w / 2, h - 3)
        for (name, s) in [("顶部", top), ("底部", bottom)] {
            let lum = (s.0 + s.1 + s.2) / 3
            XCTAssertGreaterThan(lum, 150, "\(name)白雾后应偏亮（实测 \(Int(lum))）")
            XCTAssertLessThan(lum, 250, "\(name)不能是纯白，否则页面和页边糊在一起")
        }
        XCTAssertGreaterThan((top.1 + top.2) - (top.0 * 1.6), 0,
                             "页边应是同一张照片（雾林偏冷绿，不是中性灰）")
    }

    /// 毛玻璃主题下 PDF 画布必须透明，露出渐变底（页面本身仍是白的）。
    func testGlassThemeLeavesPDFSurfaceTransparent() {
        XCTAssertEqual(Lumora.canvas(.glass), Color.clear)
    }
}

private extension Double {
    func toInt() -> Int { Int(rounded()) }
}
