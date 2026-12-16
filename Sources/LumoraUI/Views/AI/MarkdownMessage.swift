import SwiftUI
import LumoraCore

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// A ChatGPT-style assistant / user message row: Markdown + LaTeX rendering for
/// the answer, and copy / share actions beneath assistant messages. While a
/// message is still streaming we render fast plain text (no re-parse per token).
struct MarkdownMessageRow: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    let message: AIMessage

    private var isStreamingThis: Bool { reader.streamingMessageID == message.id }

    private var hasQuote: Bool {
        message.quoteLabel != nil || (message.quoteText?.isEmpty == false)
    }

    /// The quoted content the user referenced when asking, shown above their
    /// message as compact clickable chips (tap to jump back to the source page).
    private var userQuote: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let refs = message.quoteRefs, !refs.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(refs) { ref in
                        Button {
                            reader.navigate(to: ref.page)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "quote.opening")
                                    .font(.system(size: 8, weight: .semibold))
                                Text(ref.label)
                                    .font(.system(size: 10, weight: .medium))
                                    .lineLimit(1)
                                Text("\(l10n.t("第")) \(ref.page) \(l10n.t("页"))")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(l10n.t("跳到该页查看引用"))
                    }
                }
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "quote.opening").font(.system(size: 9, weight: .semibold))
                    Text(message.quoteLabel ?? l10n.t("引用内容"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(.secondary)
            }
            if let text = message.quoteText, !text.isEmpty {
                Text(inline(text))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: 300, alignment: .leading)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(0.25)))
    }

    var body: some View {
        if message.role == .user {
            VStack(alignment: .trailing, spacing: 6) {
                if hasQuote { userQuote }
                HStack {
                    Spacer(minLength: 48)
                    Text(inline(message.content))
                        .font(Lumora.Typo.body)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if isStreamingThis {
                    // Cheap, smooth path while tokens arrive.
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(message.content.isEmpty ? " " : message.content)
                            .font(Lumora.Typo.body)
                            .textSelection(.enabled)
                        Text("▍")
                            .font(Lumora.Typo.body)
                            .foregroundStyle(.secondary)
                            .opacity(0.7)
                    }
                } else {
                    MarkdownView(text: message.content)
                        .textSelection(.enabled)
                    actionRow
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            actionButton("doc.on.doc", "复制") { copy() }
            actionButton("square.and.arrow.up", "分享") { share() }
            Spacer()
            if let model = message.model {
                Text(model).font(.system(size: 9)).foregroundStyle(.tertiary)
            }
        }
        .padding(.top, 2)
    }

    private func actionButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerHelp(help)
    }

    private func copy() {
        #if canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message.content, forType: .string)
        #else
        UIPasteboard.general.string = message.content
        #endif
    }

    private func share() {
        #if canImport(AppKit)
        guard let window = NSApp.keyWindow, let view = window.contentView else { return }
        let picker = NSSharingServicePicker(items: [message.content])
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        #else
        copy()
        #endif
    }
}

/// Inline markdown with `\( ... \)` math flattened to unicode.
private func inline(_ text: String) -> AttributedString {
    let flattened = flattenInlineMath(text)
    return (try? AttributedString(
        markdown: flattened,
        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
        ?? AttributedString(flattened)
}

private func flattenInlineMath(_ text: String) -> String {
    // First wrap bare LaTeX / strip backtick-wrapped math so nothing leaks as
    // "code", then flatten each math span to unicode.
    var t = MathNormalizer.normalize(text)
    if t.contains("$$") { t = flattenMathSpans(t, pattern: #"\$\$(.+?)\$\$"#) }
    if t.contains("\\[") { t = flattenMathSpans(t, pattern: #"\\\[(.+?)\\\]"#) }
    if t.contains("\\(") { t = flattenMathSpans(t, pattern: #"\\\((.+?)\\\)"#) }
    if t.contains("$") {
        t = flattenMathSpans(t, pattern: #"(?<!\$)\$([^$\n]+?)\$(?!\$)"#)
    }
    return t
}

/// Public helper: render inline text that may contain Markdown **and** LaTeX
/// (`\(…\)`, `\[…\]`, `$…$`) as an AttributedString for short labels.
public func inlineMathMarkdown(_ text: String) -> AttributedString {
    let flattened = flattenInlineMath(text)
    return (try? AttributedString(
        markdown: flattened,
        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
        ?? AttributedString(flattened)
}

/// Replaces every match of `pattern` (group 1 = LaTeX) with its unicode rendering.
private func flattenMathSpans(_ text: String, pattern: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: pattern,
                                               options: [.dotMatchesLineSeparators]) else {
        return text
    }
    let ns = text as NSString
    var result = ""
    var last = 0
    for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        guard match.numberOfRanges > 1 else { continue }
        result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
        result += MathParser.flatten(ns.substring(with: match.range(at: 1)))
        last = match.range.location + match.range.length
    }
    result += ns.substring(from: last)
    return result
}

// MARK: - Lightweight block Markdown renderer

enum MDBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case bullet([String])
    case numbered([String])
    case code(String, String?)
    case quote(String)
    case table(headers: [String], rows: [[String]])
    case separator
    case math(String)
}

public struct MarkdownView: View {
    public let text: String
    @State private var blocks: [MDBlock] = []

    public init(text: String) { self.text = text }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .onAppear { blocks = Self.parse(text) }
        .onChange(of: text) { _, new in blocks = Self.parse(new) }
    }

    @ViewBuilder private func blockView(_ block: MDBlock) -> some View {
        switch block {
        case let .heading(level, content):
            Text(inline(content))
                .font(.system(size: level <= 1 ? 17 : (level == 2 ? 15 : 13.5), weight: .bold))
                .padding(.top, 2)
        case let .paragraph(content):
            Text(inline(content)).font(Lumora.Typo.body)
        case let .bullet(items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").font(Lumora.Typo.body).foregroundStyle(.secondary)
                        Text(inline(item)).font(Lumora.Typo.body)
                    }
                }
            }
        case let .numbered(items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(idx + 1).").font(Lumora.Typo.body).foregroundStyle(.secondary)
                        Text(inline(item)).font(Lumora.Typo.body)
                    }
                }
            }
        case let .code(codeText, lang):
            if Self.looksLikeLaTeX(codeText, lang: lang) {
                // A fenced or inline block that is really a formula: typeset it
                // instead of showing a monospace "code formula".
                centeredMath(MathNormalizer.stripMathDelimiters(codeText))
            } else {
                CodeBlockView(code: codeText, language: lang)
            }
        case let .quote(content):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.5)).frame(width: 3)
                Text(inline(content)).font(Lumora.Typo.body).foregroundStyle(.secondary)
            }
        case let .table(headers, rows):
            MarkdownTable(headers: headers, rows: rows)
        case .separator:
            Divider().padding(.vertical, 3)
        case let .math(latex):
            centeredMath(latex)
        }
    }

    /// Display math: keep the equation at its intrinsic width and center it in
    /// the column (ChatGPT-web behaviour). Never let it stretch edge to edge.
    @ViewBuilder private func centeredMath(_ latex: String) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            MathView(latex: latex)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
    }

    /// Ensure display math (`\[…\]`, `$$…$$`) sits on its own line so the block
    /// parser can typeset it — otherwise inline usage leaks raw LaTeX into text.
    static func normalizeMath(_ input: String) -> String {
        var s = input.replacingOccurrences(of: "\r\n", with: "\n")
        for pattern in [#"\\\[(.+?)\\\]"#, #"\$\$(.+?)\$\$"#] {
            guard let re = try? NSRegularExpression(pattern: pattern,
                                                    options: [.dotMatchesLineSeparators]) else { continue }
            let ns = s as NSString
            var out = ""
            var last = 0
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                out += "\n" + ns.substring(with: m.range).trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
                last = m.range.location + m.range.length
            }
            out += ns.substring(from: last)
            s = out
        }
        return s
    }

    /// Whether a fenced/inline code span is really a formula that should be
    /// typeset (e.g. the model wrapped math in ``` or tagged it `latex`).
    static func looksLikeLaTeX(_ code: String, lang: String?) -> Bool {
        let l = (lang ?? "").lowercased()
        if ["latex", "tex", "math", "katex"].contains(l) { return true }
        if l.isEmpty && MathNormalizer.containsMathyCommand(code) {
            // Avoid treating a real (multi-line) snippet that merely contains a
            // backslash command as math.
            return !code.contains("\n\n")
        }
        return false
    }

    /// Parses markdown into blocks. Internal (not private) so tests can verify
    /// that display math is recognized instead of leaking raw LaTeX.
    static func parse(_ input: String) -> [MDBlock] {
        var blocks: [MDBlock] = []
        let lines = normalizeMath(input)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var i = 0
        var paragraph: [String] = []

        func flushParagraph() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: " ")))
                paragraph.removeAll()
            }
        }

        func isDisplayMathStart(_ line: String) -> Bool {
            line.hasPrefix("\\[") || line.hasPrefix("$$")
        }

        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)

            // Display math: \[ ... \]  or  $$ ... $$
            if isDisplayMathStart(line) {
                let open = line.hasPrefix("$$") ? "$$" : "\\["
                let closing = line.hasPrefix("$$") ? "$$" : "\\]"
                var assembled = line

                func isClosed() -> Bool {
                    guard let openRange = assembled.range(of: open) else { return false }
                    let searchStart = openRange.upperBound
                    guard searchStart <= assembled.endIndex else { return false }
                    return assembled.range(of: closing, options: .backwards,
                                           range: searchStart..<assembled.endIndex) != nil
                }

                i += 1
                while !isClosed() && i < lines.count {
                    assembled += "\n" + lines[i].trimmingCharacters(in: .whitespaces)
                    i += 1
                }

                var body = assembled
                if let r = body.range(of: open) { body.removeSubrange(r) }
                if let r = body.range(of: closing, options: .backwards) { body.removeSubrange(r) }
                flushParagraph()
                blocks.append(.math(body.trimmingCharacters(in: .whitespacesAndNewlines)))
                continue
            }

            if line.hasPrefix("```") {
                flushParagraph()
                let lang = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i]); i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.code(code.joined(separator: "\n"), lang.isEmpty ? nil : lang))
                continue
            }

            if line.isEmpty {
                flushParagraph(); i += 1; continue
            }

            if line == "---" || line == "***" || line == "___" {
                flushParagraph()
                blocks.append(.separator)
                i += 1
                continue
            }

            if i + 1 < lines.count, line.contains("|"),
               lines[i + 1].trimmingCharacters(in: .whitespaces).contains("---") {
                flushParagraph()
                let headers = Self.tableCells(line)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let row = lines[i].trimmingCharacters(in: .whitespaces)
                    guard row.contains("|") else { break }
                    rows.append(Self.tableCells(row))
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            if line.hasPrefix("#") {
                flushParagraph()
                let level = line.prefix(while: { $0 == "#" }).count
                let content = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                blocks.append(.heading(min(level, 6), content))
                i += 1; continue
            }

            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flushParagraph()
                var items: [String] = []
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    if l.hasPrefix("- ") || l.hasPrefix("* ") || l.hasPrefix("+ ") {
                        items.append(String(l.dropFirst(2))); i += 1
                    } else { break }
                }
                blocks.append(.bullet(items)); continue
            }

            if line.range(of: "^\\d+\\.\\s", options: .regularExpression) != nil {
                flushParagraph()
                var items: [String] = []
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    if l.range(of: "^\\d+\\.\\s", options: .regularExpression) != nil {
                        items.append(l.replacingOccurrences(of: "^\\d+\\.\\s", with: "", options: .regularExpression))
                        i += 1
                    } else { break }
                }
                blocks.append(.numbered(items)); continue
            }

            if line.hasPrefix("> ") {
                flushParagraph()
                var quote: [String] = []
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    if l.hasPrefix("> ") { quote.append(String(l.dropFirst(2))); i += 1 } else { break }
                }
                blocks.append(.quote(quote.joined(separator: " "))); continue
            }

            paragraph.append(line)
            i += 1
        }
        flushParagraph()
        return blocks
    }

    private static func tableCells(_ line: String) -> [String] {
        line.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
            .split(separator: "|", omittingEmptySubsequences: false)
            .map { cell in
                cell.trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "^:?-{3,}:?$", with: "", options: .regularExpression)
            }
    }
}
