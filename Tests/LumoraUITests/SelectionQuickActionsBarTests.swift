import XCTest
import SwiftUI
import AppKit
@testable import LumoraUI
@testable import LumoraCore

/// 选文快捷条：Ask GPT / write notes 两个分段、紧凑、悬停可点。
@MainActor
final class SelectionQuickActionsBarTests: XCTestCase {

    private func render(width: CGFloat = 240, height: CGFloat = 34) throws -> (p: [UInt8], w: Int, h: Int) {
        let view = SelectionQuickActionsBar(onAskGPT: {}, onWriteNotes: {})
            .frame(width: width, height: height)
            .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let w = cg.width, h = cg.height
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (pixels, w, h)
    }

    private func lum(_ p: [UInt8], _ w: Int, _ x: Int, _ y: Int) -> Int {
        let i = (y * w + x) * 4
        return (Int(p[i]) + Int(p[i + 1]) + Int(p[i + 2])) / 3
    }

    func testBarShowsTwoSegmentsWithText() throws {
        let (pixels, w, h) = try render()

        // 左半（Ask GPT）与右半（write notes）都要有文字像素。
        func textPixels(from x0: Int, to x1: Int) -> Int {
            var count = 0
            for y in 0..<h {
                for x in x0..<x1 where lum(pixels, w, x, y) < 140 { count += 1 }
            }
            return count
        }
        XCTAssertGreaterThan(textPixels(from: 0, to: w / 2 - 4), 60, "Ask GPT 文案应渲染")
        XCTAssertGreaterThan(textPixels(from: w / 2 + 4, to: w), 60, "write notes 文案应渲染")

        // 中间应该有一条分隔线：接近中间的一列明显比两侧深。
        func columnDarkest(_ x: Int) -> Int {
            var minLum = 255
            for y in h / 4..<(h * 3 / 4) where lum(pixels, w, x, y) < minLum {
                minLum = lum(pixels, w, x, y)
            }
            return minLum
        }
        let mid = w / 2
        let dividerDark = (max(0, mid - 4)...min(w - 1, mid + 4)).map { columnDarkest($0) }.min() ?? 255
        XCTAssertLessThanOrEqual(dividerDark, 239, "两个分段之间应有分隔线（实测 \(dividerDark)）")
    }

    func testBarIsCompactNotAButtonRow() throws {
        let (pixels, w, h) = try render(width: 600, height: 34)
        // 条本身只占内容宽度：右侧大片区域应是白色背景。
        var rightInk = 0
        for y in 0..<h {
            for x in (w * 2 / 3)..<w where lum(pixels, w, x, y) < 200 { rightInk += 1 }
        }
        XCTAssertLessThan(rightInk, 40, "快捷条应贴合内容，不铺满整行")
    }
}
