import XCTest
import SwiftUI
@testable import LumoraUI
@testable import LumoraCore

/// Display math must behave like ChatGPT web: the equation hugs its own content
/// and is centered in the column — it must never be spread across the full
/// width of the answer panel.
@MainActor
final class MathLayoutTests: XCTestCase {

    /// Renders `view` into pixels and returns the horizontal ink bounds.
    private func inkBounds(_ view: some View, width: CGFloat, height: CGFloat) throws -> (min: Int, max: Int) {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height)
            .background(Color.white))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.nsImage, "render failed")
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))

        let w = cg.width, h = cg.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        var minX = w, maxX = -1
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let luma = (Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2])) / 3
                if luma < 235 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
        }
        XCTAssertGreaterThanOrEqual(maxX, 0, "no ink found in rendered math")
        return (minX, maxX)
    }

    func testMathViewKeepsIntrinsicWidthWhenProposedWideSpace() throws {
        // The old bug: proposing the whole column width to MathView stretched the
        // equation across it. Intrinsic width must win.
        let bounds = try inkBounds(MathView(latex: "\\frac{dy}{dt} = 0"), width: 600, height: 60)
        let inkWidth = bounds.max - bounds.min
        XCTAssertLessThan(inkWidth, 220,
                          "math stretched to \(inkWidth)pt inside a 600pt column")
    }

    func testCenteredMathSitsInTheMiddleOfTheColumn() throws {
        let view = HStack(spacing: 0) {
            Spacer(minLength: 0)
            MathView(latex: "\\frac{dy}{dt} = 0")
            Spacer(minLength: 0)
        }
        let bounds = try inkBounds(view, width: 600, height: 60)
        let mid = CGFloat(bounds.min + bounds.max) / 2
        XCTAssertEqual(mid, 300, accuracy: 20,
                       "math should be centered in the column, midX was \(mid)")
        XCTAssertLessThan(bounds.max - bounds.min, 220,
                          "centered math must keep its intrinsic width")
    }

    func testLongEquationIsNotStretchedEither() throws {
        let latex = "\\frac{dy}{dt} = \\frac{d^2y}{dt^2} = \\frac{d^3y}{dt^3} = \\cdots = 0"
        let bounds = try inkBounds(MathView(latex: latex), width: 900, height: 80)
        let inkWidth = bounds.max - bounds.min
        XCTAssertLessThan(inkWidth, 500, "a long equation must not fill the 900pt column")
        XCTAssertGreaterThan(inkWidth, 100, "content should still be rendered")
    }
}
