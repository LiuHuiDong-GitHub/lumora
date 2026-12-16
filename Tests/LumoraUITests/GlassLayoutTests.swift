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

    func testCanvasBackdropIsALightGrayBlueGradient() throws {
        let bm = try render(Lumora.GlassCanvas.backdrop, size: CGSize(width: 320, height: 240))

        let top = bm.average(CGRect(x: 8, y: 8, width: 60, height: 30))
        let bottom = bm.average(CGRect(x: 250, y: 200, width: 60, height: 30))

        for (name, s) in [("顶部", top), ("底部", bottom)] {
            XCTAssertGreaterThan(s.lum, 195, "\(name)应是浅色底（实测亮度 \(Int(s.lum))）")
            XCTAssertLessThan(s.lum, 252, "\(name)不能是纯白，玻璃层才有得糊")
            XCTAssertGreaterThan(s.b - s.r, 2.5,
                                 "\(name)应偏灰蓝（蓝通道应高于红通道，实测 B-R=\(Int(s.b - s.r))）")
        }
        XCTAssertGreaterThan(top.lum - bottom.lum, 3,
                             "上下要有明暗变化，供毛玻璃层取光（实测差 \(Int(top.lum - bottom.lum))）")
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
        if ProcessInfo.processInfo.environment["GLASS_DEBUG"] != nil {
            print("DBG size", bm.w, bm.h)
            print("DBG sidebarTop", bm.average(CGRect(x: 10, y: 40, width: 90, height: 40)))
            print("DBG sidebarBottom", bm.average(CGRect(x: 10, y: 340, width: 90, height: 40)))
            print("DBG canvasTop", bm.average(CGRect(x: 220, y: 40, width: 90, height: 40)))
            print("DBG canvasBottom", bm.average(CGRect(x: 220, y: 340, width: 90, height: 40)))
            print("DBG toolbar", bm.average(CGRect(x: 160, y: 6, width: 120, height: 14)))
            print("DBG page", bm.average(CGRect(x: 600, y: 300, width: 80, height: 80)))
        }

        let sidebarTop = bm.average(CGRect(x: 10, y: 40, width: 90, height: 40))
        let sidebarBottom = bm.average(CGRect(x: 10, y: 340, width: 90, height: 40))
        let canvasTop = bm.average(CGRect(x: 220, y: 40, width: 90, height: 40))
        let canvasBottom = bm.average(CGRect(x: 220, y: 340, width: 90, height: 40))

        // 半透明毛玻璃：比底色亮一档（透出薄雾提亮），但绝不是纯白实底。
        XCTAssertGreaterThan(sidebarTop.lum, canvasTop.lum + 1.0,
                             "侧栏应比画布亮（玻璃薄雾，实测 +\(String(format: "%.1f", sidebarTop.lum - canvasTop.lum))）")
        XCTAssertLessThan(sidebarTop.lum, 252, "半透明玻璃不能变成纯白实底")
        XCTAssertGreaterThan(252 - sidebarTop.lum, 3, "仍能看见底层颜色（没被糊死）")
        // 是「一层玻璃」而不是底色本身：与画布有可分辨差异。
        XCTAssertGreaterThan(abs(sidebarTop.lum - canvasTop.lum), 1.0,
                             "侧栏与画布应有可分辨的玻璃层差异")
    }

    // MARK: 顶部工具栏：超薄毛玻璃

    func testToolbarIsUltraThinGlassWithHairline() throws {
        let bm = try render(layout(page: false), size: CGSize(width: 460, height: 420))

        let toolbar = bm.average(CGRect(x: 160, y: 6, width: 120, height: 14))
        let canvasBelow = bm.average(CGRect(x: 160, y: 60, width: 120, height: 40))
        let sidebarBand = bm.average(CGRect(x: 10, y: 60, width: 90, height: 40))

        XCTAssertLessThan(toolbar.lum, 254, "超薄玻璃不能是纯白")
        XCTAssertGreaterThan(toolbar.lum, 190, "超薄玻璃仍应是浅色轻雾")

        // 超薄 = 比侧栏更接近底色（更透明）。
        let toolbarDelta = abs(toolbar.lum - canvasBelow.lum)
        let sidebarDelta = abs(sidebarBand.lum - canvasBelow.lum)
        XCTAssertLessThanOrEqual(toolbarDelta, sidebarDelta + 1.5,
                                 "顶栏应比侧栏更薄（顶栏Δ\(Int(toolbarDelta)) 侧栏Δ\(Int(sidebarDelta))）")

        // 底部有一条细线（浮层边界）：工具栏带内最暗的一行应明显暗于其上方。
        var darkest = 255
        for y in 0..<52 {   // 24pt @2x ≈ 48px
            darkest = min(darkest, Int(bm.average(CGRect(x: 160, y: y, width: 120, height: 1)).lum))
        }
        let body = Int(bm.average(CGRect(x: 160, y: 8, width: 120, height: 16)).lum)
        XCTAssertLessThan(darkest, body - 1,
                          "顶栏底部应有细线分隔（最暗行 \(darkest) vs 玻璃本体 \(body)）")
    }

    // MARK: 规格与设计表一致

    func testGlassLayerSpecsMatchTheDesignTable() {
        let sidebar = Lumora.glassSpec(.sidebar)
        XCTAssertEqual(sidebar.materialName, "thinMaterial")
        XCTAssertEqual(sidebar.whiteTint, 0.10, accuracy: 0.001)
        XCTAssertTrue(sidebar.hairline)
        XCTAssertGreaterThan(sidebar.shadowRadius, 0, "侧栏要有悬浮投影")

        let toolbar = Lumora.glassSpec(.toolbar)
        XCTAssertEqual(toolbar.materialName, "ultraThinMaterial", "顶栏是「超薄」毛玻璃")
        XCTAssertLessThan(toolbar.whiteTint, sidebar.whiteTint, "顶栏应比侧栏更薄")
        XCTAssertEqual(toolbar.shadowRadius, 0, "顶栏贴在窗口顶部，不需要悬浮投影")
    }

    /// PDFView 只接受纯色/图案，所以阅读区底色用「渐变图案色」：
    /// 页面保持纯白，页面周围是浅灰蓝渐变。
    func testPDFSurfaceGradientPatternIsGrayBlueNotWhite() throws {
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
            XCTAssertGreaterThan(lum, 195, "\(name)应是浅色底（实测 \(Int(lum))）")
            XCTAssertLessThan(lum, 252, "\(name)不能是纯白，否则页面和画布糊在一起")
            XCTAssertGreaterThan(s.2 - s.0, 2, "\(name)应偏灰蓝")
        }
        XCTAssertGreaterThan((top.0 + top.1 + top.2) - (bottom.0 + bottom.1 + bottom.2), 6,
                             "应有明暗变化（渐变方向）")
    }

    /// 毛玻璃主题下 PDF 画布必须透明，露出渐变底（页面本身仍是白的）。
    func testGlassThemeLeavesPDFSurfaceTransparent() {
        XCTAssertEqual(Lumora.canvas(.glass), Color.clear)
    }
}

private extension Double {
    func toInt() -> Int { Int(rounded()) }
}
