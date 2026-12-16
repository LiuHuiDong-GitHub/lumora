import XCTest
@testable import LumoraUI

/// Regression tests for formulas rendered on virtual study pages / AI answers
/// that used to show as "code" (raw LaTeX or monospace backtick spans).
final class MathNormalizerTests: XCTestCase {

    func testBareLaTeXGetsWrapped() {
        let out = MathNormalizer.normalize("求解 \\frac{1}{2} 的值")
        XCTAssertTrue(out.contains("\\("), "bare LaTeX should be wrapped as inline math: \(out)")
        XCTAssertTrue(out.contains("\\frac"))
    }

    func testBacktickWrappedMathUnwrapped() {
        let out = MathNormalizer.normalize("公式 `\\frac{a}{b}` 成立")
        XCTAssertFalse(out.contains("`"), "formula backticks must be stripped: \(out)")
        XCTAssertTrue(out.contains("\\frac"))
    }

    func testExistingDollarMathIsPreserved() {
        let out = MathNormalizer.normalize("设 $x^2$ 已知")
        XCTAssertEqual(out, "设 $x^2$ 已知", "already-delimited math must not be altered")
    }

    func testPlainProseUntouched() {
        let prose = "伺服电机是一种闭环控制系统。"
        XCTAssertEqual(MathNormalizer.normalize(prose), prose)
    }

    func testLooksLikeLaTeX() {
        XCTAssertTrue(MarkdownView.looksLikeLaTeX("\\frac{a}{b}", lang: "latex"))
        XCTAssertTrue(MarkdownView.looksLikeLaTeX("x = \\sqrt{2}", lang: nil))
        XCTAssertFalse(MarkdownView.looksLikeLaTeX("let x = 1", lang: "swift"))
        XCTAssertFalse(MarkdownView.looksLikeLaTeX("print(1)", lang: nil))
    }

    func testInlineMathMarkdownFlattensBareGreek() {
        let s = String(inlineMathMarkdown("\\alpha + \\beta").characters)
        XCTAssertTrue(s.contains("α"), "alpha should render: \(s)")
        XCTAssertTrue(s.contains("β"), "beta should render: \(s)")
        XCTAssertFalse(s.contains("\\"), "no raw LaTeX backslash should remain: \(s)")
    }

    func testStripMathDelimiters() {
        XCTAssertEqual(MathNormalizer.stripMathDelimiters("\\[ x = 1 \\]"), "x = 1")
        XCTAssertEqual(MathNormalizer.stripMathDelimiters("$x = 1$"), "x = 1")
        XCTAssertEqual(MathNormalizer.stripMathDelimiters("`\\frac{a}{b}`"), "\\frac{a}{b}")
    }
}
