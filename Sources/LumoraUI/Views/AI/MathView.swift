import SwiftUI

/// A pragmatic LaTeX subset renderer (fractions, scripts, radicals, Greek
/// letters and common math symbols) so answers show real typeset formulas
/// instead of raw `\frac{..}{..}` text.
public struct MathView: View {
    public let latex: String
    public var size: CGFloat

    public init(latex: String, size: CGFloat = 17) {
        self.latex = latex
        self.size = size
    }

    public var body: some View {
        // Natural (ideal) size on both axes: a display formula must hug its own
        // content and be centered by the caller — like ChatGPT web, where a
        // block equation never stretches to the full column width.
        MathRowView(nodes: MathParser.parse(latex), size: size)
            .fixedSize()
    }
}

// MARK: - AST

indirect enum MathNode {
    case sym(String, upright: Bool, italic: Bool)
    case frac([MathNode], [MathNode])
    case sqrt([MathNode])
    case script(base: MathNode, sup: [MathNode]?, sub: [MathNode]?)
    case row([MathNode])
}

// MARK: - Render

private struct MathRowView: View {
    let nodes: [MathNode]
    let size: CGFloat
    var body: some View {
        HStack(alignment: .center, spacing: 1.5) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
                MathNodeView(node: node, size: size)
            }
        }
    }
}

private struct MathNodeView: View {
    let node: MathNode
    let size: CGFloat

    private func font(isItalic: Bool) -> Font {
        let base = Font.system(size: size, design: .serif)
        return isItalic ? base.italic() : base
    }

    var body: some View {
        switch node {
        case let .sym(text, upright, italic):
            Text(text)
                .font(font(isItalic: italic && !upright))

        case let .frac(num, den):
            VStack(spacing: 1.5) {
                MathRowView(nodes: num, size: size * 0.82)
                Rectangle()
                    .fill(Color.primary.opacity(0.6))
                    .frame(height: 1)
                MathRowView(nodes: den, size: size * 0.82)
            }
            .padding(.horizontal, 1)

        case let .sqrt(content):
            HStack(alignment: .center, spacing: 0.5) {
                Text("√").font(.system(size: size * 1.1, design: .serif))
                MathRowView(nodes: content, size: size * 0.92)
                    .overlay(alignment: .top) {
                        Rectangle().fill(Color.primary.opacity(0.6)).frame(height: 0.8)
                    }
                    .padding(.top, 1)
            }

        case let .script(base, sup, sub):
            HStack(alignment: .center, spacing: 0.5) {
                MathNodeView(node: base, size: size)
                VStack(alignment: .leading, spacing: 0) {
                    if let sup {
                        MathRowView(nodes: sup, size: size * 0.62)
                            .baselineOffset(size * 0.34)
                    }
                    if let sub {
                        MathRowView(nodes: sub, size: size * 0.62)
                            .baselineOffset(-size * 0.12)
                    }
                }
                .offset(y: sup != nil ? -size * 0.06 : size * 0.06)
            }

        case let .row(nodes):
            MathRowView(nodes: nodes, size: size)
        }
    }
}

// MARK: - Parser

enum MathParser {
    static func parse(_ latex: String) -> [MathNode] {
        var scanner = Scanner(Array(latex))
        return scanner.parseSequence(until: nil)
    }

    /// Flatten to a plain unicode string (used for inline math in flowing text).
    static func flatten(_ latex: String) -> String {
        render(parse(latex))
    }

    private static func render(_ nodes: [MathNode]) -> String {
        nodes.map { node -> String in
            switch node {
            case let .sym(text, _, _): return text
            case let .frac(n, d):
                return "\(render(n))/\(render(d))"
            case let .sqrt(content):
                return "√(\(render(content)))"
            case let .script(base, sup, sub):
                var s = render([base])
                if let sup { s += toSuperscript(render(sup)) }
                if let sub { s += toSubscript(render(sub)) }
                return s
            case let .row(nodes): return render(nodes)
            }
        }.joined()
    }

    private static let supMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "n": "ⁿ", "i": "ⁱ", "+": "⁺", "-": "⁻", "(": "⁽", ")": "⁾"
    ]
    private static let subMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "a": "ₐ", "e": "ₑ", "i": "ᵢ", "o": "ₒ", "x": "ₓ",
        "+": "₊", "-": "₋", "(": "₍", ")": "₎"
    ]

    private static func toSuperscript(_ s: String) -> String {
        let mapped = s.compactMap { supMap[$0] }
        return mapped.isEmpty ? "^(\(s))" : String(mapped)
    }

    private static func toSubscript(_ s: String) -> String {
        let mapped = s.compactMap { subMap[$0] }
        return mapped.isEmpty ? "_(\(s))" : String(mapped)
    }

    // Commands → symbol text
    static let symbols: [String: (String, Bool)] = [
        // Greek
        "alpha": ("α", true), "beta": ("β", true), "gamma": ("γ", true),
        "delta": ("δ", true), "epsilon": ("ε", true), "varepsilon": ("ε", true),
        "zeta": ("ζ", true), "eta": ("η", true), "theta": ("θ", true),
        "iota": ("ι", true), "kappa": ("κ", true), "lambda": ("λ", true),
        "mu": ("μ", true), "nu": ("ν", true), "xi": ("ξ", true),
        "pi": ("π", true), "rho": ("ρ", true), "sigma": ("σ", true),
        "tau": ("τ", true), "upsilon": ("υ", true), "phi": ("φ", true),
        "varphi": ("φ", true), "chi": ("χ", true), "psi": ("ψ", true),
        "omega": ("ω", true),
        "Gamma": ("Γ", false), "Delta": ("Δ", false), "Theta": ("Θ", false),
        "Lambda": ("Λ", false), "Xi": ("Ξ", false), "Pi": ("Π", false),
        "Sigma": ("Σ", false), "Phi": ("Φ", false), "Psi": ("Ψ", false),
        "Omega": ("Ω", false),
        // Operators / relations
        "times": ("×", false), "cdot": ("·", false), "pm": ("±", false),
        "mp": ("∓", false), "div": ("÷", false), "ast": ("∗", false),
        "le": ("≤", false), "leq": ("≤", false), "ge": ("≥", false),
        "geq": ("≥", false), "ne": ("≠", false), "neq": ("≠", false),
        "approx": ("≈", false), "equiv": ("≡", false), "sim": ("∼", false),
        "propto": ("∝", false), "infty": ("∞", false),
        "sum": ("∑", false), "prod": ("∏", false), "int": ("∫", false),
        "partial": ("∂", false), "nabla": ("∇", false),
        "to": ("→", false), "rightarrow": ("→", false), "Rightarrow": ("⇒", false),
        "leftarrow": ("←", false), "leftrightarrow": ("↔", false),
        "cdots": ("⋯", false), "ldots": ("…", false), "dots": ("…", false),
        "prime": ("′", false), "degree": ("°", false), "circ": ("∘", false),
        "angle": ("∠", false), "perp": ("⊥", false), "parallel": ("∥", false),
        "in": ("∈", false), "notin": ("∉", false), "subset": ("⊂", false),
        "cup": ("∪", false), "cap": ("∩", false), "forall": ("∀", false),
        "exists": ("∃", false), "emptyset": ("∅", false),
        "lbrace": ("{", false), "rbrace": ("}", false),
        "langle": ("⟨", false), "rangle": ("⟩", false),
        "vert": ("|", false), "Vert": ("‖", false),
        // Spacing (render as thin space)
        ",": (" ", false), ";": (" ", false), ":": (" ", false),
        "quad": ("  ", false), "qquad": ("    ", false), " ": (" ", false),
        "\\": (" ", false), "&": (" ", false)
    ]
}

private struct Scanner {
    var chars: [Character]
    var i = 0

    init(_ chars: [Character]) { self.chars = chars }

    var isAtEnd: Bool { i >= chars.count }
    func peek() -> Character? { i < chars.count ? chars[i] : nil }

    mutating func skipSpaces() {
        while let c = peek(), c == " " || c == "\n" || c == "\t" { i += 1 }
    }

    /// Parse a sequence, stopping at `until` characters (e.g. "}").
    mutating func parseSequence(until: Set<Character>?) -> [MathNode] {
        var nodes: [MathNode] = []
        while let c = peek() {
            if let until, until.contains(c) { break }
            if c == " " || c == "\n" || c == "\t" { i += 1; continue }
            var atom = parseAtom()
            atom = attachScripts(to: atom)
            nodes.append(atom)
        }
        return nodes
    }

    private mutating func attachScripts(to base: MathNode) -> MathNode {
        var sup: [MathNode]?
        var sub: [MathNode]?
        while let c = peek(), c == "^" || c == "_" {
            i += 1
            let group = parseScriptGroup()
            if c == "^" { sup = group } else { sub = group }
        }
        if sup == nil, sub == nil { return base }
        return .script(base: base, sup: sup, sub: sub)
    }

    private mutating func parseScriptGroup() -> [MathNode] {
        skipSpaces()
        if peek() == "{" {
            i += 1
            let inner = parseSequence(until: ["}"])
            if peek() == "}" { i += 1 }
            return inner
        }
        // single token
        let atom = parseAtom()
        return [atom]
    }

    private mutating func parseAtom() -> MathNode {
        guard let c = peek() else { return .sym("", upright: true, italic: false) }

        if c == "\\" {
            i += 1
            // Command
            var name = ""
            while let ch = peek(), ch.isLetter { name.append(ch); i += 1 }
            if name.isEmpty, let ch = peek() { name = String(ch); i += 1 }

            switch name {
            case "frac":
                let num = parseBraceGroup()
                let den = parseBraceGroup()
                return .frac(num, den)
            case "sqrt":
                let content = parseBraceGroup()
                return .sqrt(content)
            case "text", "mathrm", "operatorname":
                let content = parseBraceGroup()
                return .sym(MathParser.flattenNodes(content), upright: true, italic: false)
            case "mathbf":
                let content = parseBraceGroup()
                return .sym(MathParser.flattenNodes(content), upright: true, italic: false)
            case "begin", "end":
                // Environments (e.g. aligned) are flattened; drop the name + arg.
                _ = parseBraceGroup()
                return .sym("", upright: true, italic: false)
            case "left", "right", "big", "Big", "bigl", "bigr":
                skipSpaces()
                if let d = peek() {
                    i += 1
                    let mapped: String = d == "." ? "" : String(d)
                    return .sym(mapped, upright: true, italic: false)
                }
                return .sym("", upright: true, italic: false)
            default:
                if let (text, isItalic) = MathParser.symbols[name] {
                    return .sym(text, upright: !isItalic, italic: isItalic)
                }
                // Unknown command → show its name (better than dropping it).
                return .sym(name, upright: true, italic: false)
            }
        }

        if c == "{" {
            i += 1
            let inner = parseSequence(until: ["}"])
            if peek() == "}" { i += 1 }
            return .row(inner)
        }

        if c == "}" { i += 1; return .row([]) }

        i += 1
        let s = String(c)
        if c.isLetter {
            let greekLike = s.unicodeScalars.contains { $0.value > 0x370 }
            return .sym(s, upright: false, italic: !greekLike)
        }
        return .sym(s, upright: true, italic: false)
    }

    private mutating func parseBraceGroup() -> [MathNode] {
        skipSpaces()
        if peek() == "{" {
            i += 1
            let inner = parseSequence(until: ["}"])
            if peek() == "}" { i += 1 }
            return inner
        }
        if let c = peek(), c == "\\" {
            let atom = parseAtom()
            return [atom]
        }
        if let c = peek() {
            i += 1
            return [.sym(String(c), upright: true, italic: false)]
        }
        return []
    }
}

extension MathParser {
    static func flattenNodes(_ nodes: [MathNode]) -> String {
        nodes.map { node -> String in
            switch node {
            case let .sym(text, _, _): return text
            case let .row(items): return flattenNodes(items)
            case let .frac(n, d): return " \(flattenNodes(n))/\(flattenNodes(d)) "
            case let .sqrt(c): return "√(\(flattenNodes(c)))"
            case let .script(base, sup, sub):
                var s = flattenNodes([base])
                if let sup { s += "^\(flattenNodes(sup))" }
                if let sub { s += "_\(flattenNodes(sub))" }
                return s
            }
        }.joined()
    }
}
