import XCTest
@testable import LumoraUI

/// Validates the LaTeX subset parser used by the AI answer renderer.
final class MathRenderingTests: XCTestCase {

    func testFractionAndScriptsFlatten() {
        // The exact formulas the user reported as showing raw LaTeX.
        let f1 = MathParser.flatten("\\omega = \\frac{d\\theta}{dt}")
        XCTAssertTrue(f1.contains("ω"), "omega should map to ω, got: \(f1)")
        XCTAssertTrue(f1.contains("θ"), "theta should map to θ, got: \(f1)")
        XCTAssertTrue(f1.contains("/"), "fraction should flatten with a solidus, got: \(f1)")
        XCTAssertFalse(f1.contains("\\frac"), "raw \\frac must not survive: \(f1)")

        let f2 = MathParser.flatten("\\alpha = \\frac{d\\omega}{dt} = \\frac{d^2\\theta}{dt^2}")
        XCTAssertFalse(f2.contains("\\"), "no backslash commands should remain: \(f2)")
        XCTAssertTrue(f2.contains("²"), "d^2 should become a superscript: \(f2)")

        let f3 = MathParser.flatten("\\omega = \\frac{2\\pi n}{60}")
        XCTAssertTrue(f3.contains("π"), "pi should map to π: \(f3)")

        let f4 = MathParser.flatten("T_e = K_t I")
        XCTAssertTrue(f4.contains("T") && f4.contains("K"), "identifiers preserved: \(f4)")
    }

    func testGreekAndSymbols() {
        let cases: [(String, String)] = [
            ("\\theta", "θ"), ("\\omega", "ω"), ("\\alpha", "α"),
            ("\\pi", "π"), ("\\psi", "ψ"), ("\\times", "×"),
            ("\\cdot", "·"), ("\\le", "≤"), ("\\ge", "≥"), ("\\approx", "≈")
        ]
        for (latex, expected) in cases {
            XCTAssertTrue(MathParser.flatten(latex).contains(expected),
                          "\(latex) → expected \(expected), got \(MathParser.flatten(latex))")
        }
    }

    func testSqrtAndText() {
        let s = MathParser.flatten("\\sqrt{x^2 + y^2}")
        XCTAssertTrue(s.contains("√"), "sqrt should map to √: \(s)")
        let t = MathParser.flatten("\\text{rpm}")
        XCTAssertTrue(t.contains("rpm"), "text group preserved: \(t)")
    }

    func testParsingDoesNotCrashOnMalformedInput() {
        // Unbalanced braces / dangling commands must not hang or crash.
        _ = MathParser.flatten("\\frac{a}{")
        _ = MathParser.flatten("\\")
        _ = MathParser.flatten("x^{")
        _ = MathParser.flatten("")
    }
}
