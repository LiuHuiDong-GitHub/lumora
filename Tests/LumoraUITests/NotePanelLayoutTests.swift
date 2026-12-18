import XCTest
import SwiftUI
import AppKit
@testable import LumoraUI
@testable import LumoraCore

/// 笔记面板版式断言（像素级）：
/// 1. 没有 "write notes / 第 N 页" 标题行，第一行是胶囊分段选择器；
/// 2. 内容区（文字编辑器）与面板左右两侧、底部对齐；
/// 3. 当天首次进入时显示一次「笔记自动保存 · 按Esc键可退出笔记」占位，之后不再显示。
@MainActor
final class NotePanelLayoutTests: XCTestCase {

    private let state = ReaderState.shared
    private let bounds = CGSize(width: 900, height: 700)

    override func setUp() async throws {
        state.notes = []
        state.closeNotePanel()
        state.notePanelFrame = .default
        state.isDirty = false
        UserDefaults.standard.removeObject(forKey: NotePanelHint.defaultsKey)
        // 面板页签是跨打开共享的全局状态，这里显式固定，
        // 否则别的用例留下的「稿图」页签会让版式断言测量错对象。
        state.notePanelMode = .text
    }

    override func tearDown() async throws {
        state.notes = []
        state.closeNotePanel()
        state.notePanelFrame = .default
        state.isDirty = false
        UserDefaults.standard.removeObject(forKey: NotePanelHint.defaultsKey)
    }

    private struct Bitmap {
        let p: [UInt8]; let w: Int; let h: Int
        func lum(_ x: Int, _ y: Int) -> Int {
            let i = (y * w + x) * 4
            return (Int(p[i]) + Int(p[i + 1]) + Int(p[i + 2])) / 3
        }
    }

    private func render(_ seed: String? = nil) throws -> Bitmap {
        let panel = NotePanelView(bounds: bounds, genieTarget: nil, onClosed: {})
            .environment(state)
        let host = NSHostingView(rootView: panel)
        host.frame = CGRect(origin: .zero, size: bounds)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let w = rep.pixelsWide, h = rep.pixelsHigh
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(try XCTUnwrap(rep.cgImage), in: CGRect(x: 0, y: 0, width: w, height: h))

        if let seed {
            let target = NotePanelTarget(annotationID: "layout-\(seed)", pageNumber: 2)
            state.openNotePanel(annotationID: target.annotationID, page: 2)
            state.upsertNotePanel(target: target, content: seed,
                                  source: .keyboard, imageBase64s: [], strokes: [])
        }
        return Bitmap(p: pixels, w: w, h: h)
    }

    /// 面板矩形（points → 2x 位图像素）。
    /// 顶部留白仍是 14pt（=28px），左右与底部现在为 0（按新需求贴边）。
    private struct Panel {
        let r: CGRect
        let gutterPx: Int = 0          // 左右内边距 = 0
        let topPaddingPx: Int = 28
        var minX: Int { Int(r.minX) }; var maxX: Int { Int(r.maxX) }
        var minY: Int { Int(r.minY) }; var maxY: Int { Int(r.maxY) }
        var midX: Int { Int(r.midX) }
        var midY: Int { Int(r.midY) }
    }
    private var panel: Panel {
        Panel(r: NotePanelFrame.centered(in: bounds).rect.applying(CGAffineTransform(scaleX: 2, y: 2)))
    }

    /// 捕获素材色（picker 和 editor 之间的间隙行）。
    private func materialLum(_ bm: Bitmap) -> Int {
        bm.lum(panel.midX, panel.minY + 112)   // picker 下方 10pt 间隙行
    }

    /// 在某行上，找出连续的、明显深于素材的像素段（编辑器填充 / 文字）。
    private func darkRun(_ bm: Bitmap, _ y: Int, _ from: Int, _ to: Int) -> (Int, Int)? {
        var start: Int? = nil
        var best: (Int, Int)?
        for x in stride(from: from, to: to, by: 1) where bm.lum(x, y) < 236 {
            if start == nil { start = x }
            best = (start!, x)
        }
        return best
    }

    // MARK: 1. 第一行是胶囊分段选择器，不是标题行

    func testTopRowIsModeSwitcherNotATitle() throws {
        state.openNotePanel(annotationID: "ann-1", page: 2)
        let bm = try render()

        // 胶囊行（约 16..48pt）应横跨整个面板内宽：两端都是胶囊，中间要么是
        // 胶囊底（~227）要么是选中项的白色滑块（~250），绝不会是素材底（~241）。
        let pickerY = panel.minY + 64
        // 分段选择器有三个标签，横跨面板大部分宽度；量它的实际跨度，
        // 而不是假定它一定贴边（左右内边距为 0 后，选择器仍自带呼吸感）。
        var darkCount = 0
        var firstDark: Int?
        var lastDark: Int?
        for x in panel.minX + 2 ..< panel.maxX - 2 where bm.lum(x, pickerY) < 235 {
            darkCount += 1
            if firstDark == nil { firstDark = x }
            lastDark = x
        }
        XCTAssertGreaterThan(darkCount, 120, "第一行应是一排分段选择器标签")
        guard let first = firstDark, let last = lastDark else {
            XCTFail("第一行找不到分段选择器"); return
        }
        let spread = Double(last - first) / Double(panel.maxX - panel.minX)
        XCTAssertGreaterThan(spread, 0.40,
                             "分段选择器应横跨面板大部分宽度（实测 \(Int(spread * 100))%）")

        // 标题行存在时，标题文字会占据顶部留白（约 6..24pt）；移除后该区域干净。
        var darkAboveCapsule = 0
        for y in panel.minY + 12 ..< panel.minY + 24 {
            for x in panel.minX + 12 ..< panel.minX + panel.maxX / 2 where bm.lum(x, y) < 150 {
                darkAboveCapsule += 1
            }
        }
        XCTAssertEqual(darkAboveCapsule, 0,
                       "标题行已移除，顶部留白不应再有标题文字")
    }

    // MARK: 2. 内容与面板左右、底部对齐

    func testContentAlignsToPanelSidesAndBottom() throws {
        state.openNotePanel(annotationID: "ann-2", page: 2)
        let bm = try render("版式对齐探测：左右和底部都应贴齐。")
        let bg = materialLum(bm)
        let innerFromLeft = panel.minX + panel.gutterPx
        let innerToRight = panel.maxX - panel.gutterPx

        // 左边缘：左右内边距为 0，内容应几乎贴住面板左边界。
        guard let left = darkRun(bm, panel.midY + 80, innerFromLeft, innerFromLeft + 24)?.0 else {
            XCTFail("找不到内容区左边缘"); return
        }
        XCTAssertLessThan(abs(left - innerFromLeft), 6,
                          "内容左边缘应贴住面板左边（测得 \(left - panel.minX)px，期望 0px）")

        // 右边缘。
        guard let right = darkRun(bm, panel.midY + 80, innerToRight - 24, innerToRight)?.1 else {
            XCTFail("找不到内容区右边缘"); return
        }
        XCTAssertLessThan(abs(right - innerToRight), 6,
                          "内容右边缘应贴住面板右边（测得 \(panel.maxX - right)px，期望 0px）")

        // 底边：最低的、横跨面板绝大部分宽度的编辑器底行，应在面板底内边附近。
        var bottomEdge: Int? = nil
        for y in stride(from: panel.maxY - 6, to: panel.midY, by: -1) {
            var run = 0
            for x in panel.minX + panel.gutterPx ..< panel.maxX - panel.gutterPx where bm.lum(x, y) < 236 { run += 1 }
            if run > (panel.maxX - panel.minX - 2 * panel.gutterPx) * 4 / 5 {
                bottomEdge = y; break
            }
        }
        guard let bottom = bottomEdge else { XCTFail("找不到内容区底边"); return }
        let gapToPanelBottom = panel.maxY - bottom
        XCTAssertLessThan(gapToPanelBottom, 10, "底部内边距为 0，内容应贴齐面板底（差 \(gapToPanelBottom)px）")
        XCTAssertGreaterThanOrEqual(gapToPanelBottom, 0, "内容不应把面板底撑爆")
    }

    // MARK: 3. 当天首次进入显示一次占位提示

    func testFirstVisitHintAppearsOnce() throws {
        state.openNotePanel(annotationID: "ann-hint", page: 2)
        // 第一次渲染：面板空，当天尚未显示提示 → 占位文字应在编辑器中央出现。
        let first = try render()
        var hintPx = 0
        for y in panel.minY + 300 ..< panel.minY + 900 {
            for x in panel.minX + 80 ..< panel.maxX - 80 where bmLum(first, x, y) < 200 {
                hintPx += 1
            }
        }
        XCTAssertGreaterThan(hintPx, 40,
                             "首次进入空笔记面板时应看到占位提示文字（像素点 \(hintPx)）")

        // 第二次渲染：提示已标记显示 → 不再出现。
        let second = try render()
        hintPx = 0
        for y in panel.minY + 300 ..< panel.minY + 900 {
            for x in panel.minX + 80 ..< panel.maxX - 80 where bmLum(second, x, y) < 200 {
                hintPx += 1
            }
        }
        XCTAssertEqual(hintPx, 0,
                       "当天内不应重复显示占位提示（像素点 \(hintPx)）")
    }

    private func bmLum(_ bm: Bitmap, _ x: Int, _ y: Int) -> Int {
        bm.lum(x, y)
    }
}
