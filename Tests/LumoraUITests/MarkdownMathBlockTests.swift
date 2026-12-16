import XCTest
@testable import LumoraUI

/// Verifies the Markdown block parser recognizes display math instead of
/// leaving raw LaTeX (`\frac`, `\[ ... \]`) in a paragraph.
final class MarkdownMathBlockTests: XCTestCase {

    private func mathBlocks(_ blocks: [MDBlock]) -> [String] {
        blocks.compactMap { block in
            if case let .math(latex) = block { return latex }
            return nil
        }
    }

    func testDisplayMathBecomesMathBlock() {
        let answer = """
        角位移、角速度与角加速度

        \\[ \\omega = \\frac{d\\theta}{dt} \\]

        \\[ \\alpha = \\frac{d\\omega}{dt} = \\frac{d^2\\theta}{dt^2} \\]

        其中：\\theta 为转角。
        """
        let blocks = MarkdownView.parse(answer)
        let math = mathBlocks(blocks)
        XCTAssertEqual(math.count, 2, "expected two display-math blocks, got: \(math)")
        XCTAssertTrue(math[0].contains("\\frac"), "math block keeps LaTeX for MathView: \(math[0])")
        XCTAssertFalse(math[0].contains("\\["), "delimiters must be stripped: \(math[0])")

        // No paragraph should still contain a raw display delimiter.
        for block in blocks {
            if case let .paragraph(text) = block {
                XCTAssertFalse(text.contains("\\["), "paragraph leaked display math: \(text)")
            }
        }
    }

    func testDollarMathBecomesMathBlock() {
        let blocks = MarkdownView.parse("$$ T_e = K_t I $$")
        XCTAssertEqual(mathBlocks(blocks).count, 1)
        XCTAssertEqual(mathBlocks(blocks).first, "T_e = K_t I")
    }

    func testMultilineDisplayMath() {
        let answer = """
        \\[
        T_e = \\frac{3}{2} p \\left[ \\psi_f i_q + (L_d - L_q) i_d i_q \\right]
        \\]
        """
        let math = mathBlocks(MarkdownView.parse(answer))
        XCTAssertEqual(math.count, 1, "expected one multi-line math block, got: \(math)")
        XCTAssertTrue(math[0].contains("\\left["), "body preserved: \(math[0])")
        XCTAssertFalse(math[0].contains("\\]"), "closing delimiter stripped: \(math[0])")
    }

    func testPlainAnswerHasNoMathBlocks() {
        let blocks = MarkdownView.parse("伺服电机是一种闭环控制系统。")
        XCTAssertTrue(mathBlocks(blocks).isEmpty)
        XCTAssertTrue(blocks.contains { if case .paragraph = $0 { return true }; return false })
    }

    /// Regression: display math written mid-sentence (text before `\[ … \]` on
    /// the same line) used to leak raw LaTeX into the paragraph.
    func testMidLineDisplayMathIsRecognized() {
        let answer = "由初始条件可得 \\[ x(t) = x(0)e^{-at} \\] 因此系统状态指数衰减。"
        let blocks = MarkdownView.parse(answer)
        let math = mathBlocks(blocks)
        XCTAssertEqual(math.count, 1, "mid-line display math should become a math block: \(math)")
        XCTAssertTrue(math[0].contains("e^{-at}"), "body preserved: \(math[0])")
        for block in blocks {
            if case let .paragraph(text) = block {
                XCTAssertFalse(text.contains("\\["), "paragraph leaked display math: \(text)")
            }
        }
    }
}
