import Foundation

/// Normalizes model-produced text so LaTeX renders as typeset formulas instead
/// of leaking as "code". Three failure modes are handled, all of which show up
/// in AI answers and on virtual study pages:
///
/// 1. **Bare LaTeX** with no delimiters (`\frac{a}{b}` inside a sentence) — the
///    AI sometimes omits `\(…\)`. We wrap such runs so they get typeset.
/// 2. **Backtick-wrapped math** (`` `\frac{a}{b}` ``) — shown today as inline
///    code (monospace), i.e. "code formula". We strip the backticks.
/// 3. Already-delimited math (`$…$`, `\(…\)`, `\[…\]`, `$$…$$`) is protected so
///    it is never double-wrapped or altered.
enum MathNormalizer {

    /// LaTeX commands that signal real math (vs. a stray backslash in prose).
    private static let mathyCommands: Set<String> = [
        "frac", "sqrt", "sum", "prod", "int", "oint", "lim", "partial", "nabla",
        "infty", "times", "cdot", "pm", "mp", "div", "ast", "le", "leq", "ge",
        "geq", "ne", "neq", "approx", "equiv", "sim", "propto", "to", "rightarrow",
        "Rightarrow", "leftarrow", "leftrightarrow", "cdots", "ldots", "dots",
        "left", "right", "begin", "end", "overline", "underline", "hat", "vec",
        "bar", "overline", "mathrm", "text", "mathbf", "operatorname", "degree",
        "circ", "angle", "perp", "parallel", "in", "notin", "subset", "cup", "cap",
        "forall", "exists", "emptyset", "lbrace", "rbrace", "langle", "rangle",
        "vert", "Vert", "alpha", "beta", "gamma", "delta", "epsilon", "varepsilon",
        "zeta", "eta", "theta", "iota", "kappa", "lambda", "mu", "nu", "xi", "pi",
        "rho", "sigma", "tau", "upsilon", "phi", "varphi", "chi", "psi", "omega",
        "Gamma", "Delta", "Theta", "Lambda", "Xi", "Pi", "Sigma", "Phi", "Psi",
        "Omega"
    ]

    /// A contiguous run of LaTeX token(s): `\cmd{…}` groups and scripts.
    private static let runPattern =
        #"(?:\\[a-zA-Z]+(?:\{[^{}]*\})*|\^\{[^{}]*\}|\^[A-Za-z0-9]|_\{[^{}]*\}|_[A-Za-z0-9])+"#
    private static let mathDelimiterPatterns = [
        #"\$\$[\s\S]+?\$\$"#, #"\\\[[\s\S]+?\\\]"#, #"\\\([\s\S]+?\\\)"#,
        #"(?<!\$)\$[^$\n]+?\$(?!\$)"#
    ]

    /// Full normalization for inline/paragraph text.
    static func normalize(_ input: String) -> String {
        var text = unwrapBacktickMath(input)
        // Protect already-delimited math behind sentinels.
        var protected: [String] = []
        for pattern in mathDelimiterPatterns {
            text = replaceMatches(text, pattern: pattern) { match in
                protected.append(match)
                return sentinel(protected.count - 1)
            }
        }
        // Wrap bare LaTeX runs that contain a real math command.
        text = replaceMatches(text, pattern: runPattern) { run in
            guard run.contains("\\"), containsMathyCommand(run) else { return run }
            return "\\(\(run)\\)"
        }
        // Restore protected math.
        for (i, original) in protected.enumerated() {
            text = text.replacingOccurrences(of: sentinel(i), with: original)
        }
        return text
    }

    /// Whether a raw string contains a recognizable math command.
    static func containsMathyCommand(_ text: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: #"\\([a-zA-Z]+)"#) else { return false }
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        where m.numberOfRanges > 1 {
            if mathyCommands.contains(ns.substring(with: m.range(at: 1))) { return true }
        }
        return false
    }

    /// Strip math delimiters / surrounding backticks from a string that is
    /// entirely a formula (used when a fenced code block actually holds LaTeX).
    static func stripMathDelimiters(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Drop a single pair of surrounding backticks.
        if s.hasPrefix("`") && s.hasSuffix("`") && s.count > 2 {
            s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for (open, close) in [("\\[", "\\]"), ("\\(", "\\)"), ("$$", "$$")] {
            if s.hasPrefix(open), s.hasSuffix(close), s.count > open.count + close.count - 1 {
                s = String(s.dropFirst(open.count).dropLast(close.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        if s.hasPrefix("$"), s.hasSuffix("$"), s.count > 2 {
            s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    // MARK: - Helpers

    private static func sentinel(_ i: Int) -> String { "\u{E000}\(i)\u{E001}" }

    /// Replace inline-code spans (`` `…` ``) whose content is LaTeX with the
    /// bare content, so they typeset instead of rendering as monospace code.
    private static func unwrapBacktickMath(_ input: String) -> String {
        replaceMatches(input, pattern: #"`([^`\n]+)`"#) { match in
            let inner = match.dropFirst().dropLast()
            return containsMathyCommand(String(inner)) ? String(inner) : match
        }
    }

    private static func replaceMatches(_ text: String, pattern: String,
                                       _ transform: (String) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern,
                                                options: [.dotMatchesLineSeparators]) else {
            return text
        }
        let ns = text as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            result += transform(ns.substring(with: m.range))
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}
