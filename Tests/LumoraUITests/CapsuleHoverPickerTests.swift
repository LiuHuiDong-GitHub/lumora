import XCTest
import SwiftUI
@testable import LumoraUI

/// CapsuleHoverPicker：鼠标滑过哪，中间那颗胶囊就跟着哪（弹性过渡）；
/// 不用点击也能把内容层滑到对应位置。
@MainActor
final class CapsuleHoverPickerTests: XCTestCase {

    /// Renders `view` at `width × height` points and returns its pixel bytes.
    private func render(_ view: some View, width: CGFloat, height: CGFloat) throws -> (pixels: [UInt8], w: Int, h: Int) {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height)
            .background(Color.white))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.nsImage, "render failed")
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))

        let w = cg.width, h = cg.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (pixels, w, h)
    }

    /// Horizontal extent of the white slide thumb, measured only across the
    /// middle rows (the rounded container's corners are white too).
    private func thumbExtent(_ pixels: [UInt8], _ w: Int, _ h: Int) -> (minX: Int, maxX: Int)? {
        func isWhite(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return pixels[i] > 248 && pixels[i + 1] > 248 && pixels[i + 2] > 248 && pixels[i + 3] > 240
        }
        var minX = w, maxX = -1
        for y in Int(Double(h) * 0.42)...Int(Double(h) * 0.58) {
            for x in 6..<(w - 6) where isWhite(x, y) {
                minX = min(minX, x); maxX = max(maxX, x)
            }
        }
        return maxX >= 0 ? (minX, maxX) : nil
    }

    func testThumbStartsOverTheSelectedSegment() throws {
        let view = CapsuleHoverPicker(items: ["文字", "手稿", "稿图"],
                                      selection: .constant("文字")) { $0 }
        let (pixels, w, h) = try render(view, width: 300, height: 40)
        let thumb = try XCTUnwrap(thumbExtent(pixels, w, h))
        XCTAssertLessThan(Double(thumb.maxX - thumb.minX), 110, "thumb should sit over one segment")
        let thumbX = (thumb.minX + thumb.maxX) / 2
        XCTAssertLessThan(thumbX, w / 3, "with the first item selected, thumb is in the left third")
    }

    func testThumbFollowsTheSelection() throws {
        let view = CapsuleHoverPicker(items: ["文字", "手稿", "稿图"],
                                      selection: .constant("稿图")) { $0 }
        let (pixels, w, h) = try render(view, width: 300, height: 40)
        let thumb = try XCTUnwrap(thumbExtent(pixels, w, h))
        let thumbX = (thumb.minX + thumb.maxX) / 2
        XCTAssertGreaterThan(thumbX, w * 2 / 3, "thumb follows selection into the right third")
    }
}
