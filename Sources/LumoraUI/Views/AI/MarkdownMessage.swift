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
                    .font(.system(size: 12))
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
                if let attachments = message.attachments, !attachments.isEmpty {
                    attachmentRow(attachments)
                }
                if hasQuote { userQuote }
                HStack {
                    Spacer(minLength: 48)
                    Text(inline(message.content))
                        .font(.system(size: 14))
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
                if isStreamingThis && message.content.isEmpty {
                    ThinkingIndicator()
                } else if isStreamingThis {
                    // Cheap, smooth path while tokens arrive.
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(message.content.isEmpty ? " " : message.content)
                            .font(.system(size: 14))
                            .textSelection(.enabled)
                        Text("▍")
                            .font(.system(size: 14))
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

    /// 图片 / 附件缩略图：点图片放大查看，点文件直接在系统里打开
    /// （和 ChatGPT 网页版一致）。
    @ViewBuilder private func attachmentRow(_ items: [MessageAttachment]) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(items) { item in
                Button {
                    openAttachment(item)
                } label: {
                    if let base64 = item.thumbnailBase64, let data = Data(base64Encoded: base64),
                       let image = PlatformImage(data: data) {
                        Image(platform: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 92, height: 68)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10)))
                    } else {
                        HStack(spacing: 5) {
                            Image(systemName: item.kind == .file ? "doc.fill" : "photo")
                                .font(.system(size: 11))
                            Text(item.label)
                                .font(.system(size: 10.5))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .buttonStyle(.plain)
                .help(item.kind == .file ? l10n.t("打开附件") : l10n.t("查看大图"))
            }
        }
        .frame(maxWidth: 320, alignment: .trailing)
    }

    private func openAttachment(_ item: MessageAttachment) {
        if item.kind == .file, let path = item.filePath {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            return
        }
        if let base64 = item.thumbnailBase64, let data = Data(base64Encoded: base64),
           let image = PlatformImage(data: data) {
            ViewerWindow.show(image: image, title: item.label)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            actionButton("doc.on.doc", "复制") { copy() }
            // ChatGPT 式的「生成链接」：写一份自包含 HTML 快照并复制 file:// 链接。
            actionButton("link", "生成分享链接") { makeShareLink() }
            // 「下载当前」：把这条问答存成 Markdown。
            actionButton("arrow.down.circle", "下载这条回答") { download() }
            Spacer()
            if let stageHint = shareHint {
                Text(stageHint)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.accentColor)
                    .transition(.opacity)
            }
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

    /// 生成本地自包含 HTML 快照 → 复制 `file://` 链接（ChatGPT「分享」的本地等价物）。
    private func makeShareLink() {
        let book = reader.pdfInfo.fileName.isEmpty ? "Lumora" : reader.pdfInfo.fileName
        do {
            let url = try AiExportService.shareHTML(question: questionText,
                                                    message: message,
                                                    bookTitle: book)
            #if canImport(AppKit)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
            #endif
            flashHint(l10n.t("链接已复制"))
        } catch {
            flashHint(l10n.t("生成链接失败"))
        }
    }

    /// 下载当前这条回答（Markdown）。
    private func download() {
        #if canImport(AppKit)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        let stem = AiExportService.safeFileStem(questionText)
        panel.nameFieldStringValue = "\(stem).md"
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            let book = reader.pdfInfo.fileName.isEmpty ? "Lumora" : reader.pdfInfo.fileName
            let md = AiExportService.markdown(question: questionText, message: message,
                                              bookTitle: book)
            try? md.write(to: url, atomically: true, encoding: .utf8)
        }
        #endif
    }

    /// 这条回答对应的问题（会话里最近的一条用户消息）。
    private var questionText: String {
        let messages = reader.currentConversation()?.messages ?? []
        if let idx = messages.firstIndex(where: { $0.id == message.id }) {
            for i in stride(from: idx - 1, through: 0, by: -1)
            where messages[i].role == .user {
                return messages[i].content
            }
        }
        return String(message.content.prefix(24))
    }

    @State private var shareHint: String?

    private func flashHint(_ text: String) {
        shareHint = text
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1600))
            if shareHint == text { shareHint = nil }
        }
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
        VStack(alignment: .leading, spacing: 10) {
            // 连续的纯文本块（标题/段落/列表/引用）合并成**一个** Text：
            // SwiftUI 的 textSelection 只能在一个 Text 内工作，拆成多个视图时
            // 用户没法跨段落选多行、也复制不全。公式/代码/表格仍单独渲染。
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                switch run {
                case .text(let content):
                    Text(content)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                case .block(let block):
                    blockView(block)
                }
            }
        }
        .onAppear { blocks = Self.parse(text) }
        .onChange(of: text) { _, new in blocks = Self.parse(new) }
    }

    private enum Run {
        case text(AttributedString)
        case block(MDBlock)
    }

    /// 把 blocks 分组：可合并的连续文本 → 一个 AttributedString；其余各自成块。
    private var runs: [Run] {
        var result: [Run] = []
        var buffer = AttributedString()
        var bufferEmpty = true

        func flush() {
            if !bufferEmpty { result.append(.text(buffer)) }
            buffer = AttributedString()
            bufferEmpty = true
        }

        for block in blocks {
            if let piece = Self.textRun(block) {
                if !bufferEmpty {
                    var sep = AttributedString("\n\n")
                    sep.font = .system(size: 14)
                    buffer.append(sep)
                }
                buffer.append(piece)
                bufferEmpty = false
            } else {
                flush()
                result.append(.block(block))
            }
        }
        flush()
        return result
    }

    /// 一个 block 若只是文字，就返回可合并的富文本；返回 nil 表示要单独渲染。
    private static func textRun(_ block: MDBlock) -> AttributedString? {
        switch block {
        case let .heading(level, content):
            var a = inline(content)
            a.font = .system(size: level <= 1 ? 17 : (level == 2 ? 15.5 : 14), weight: .bold)
            return a
        case let .paragraph(content):
            var a = inline(content)
            a.font = .system(size: 14)
            return a
        case let .bullet(items):
            var a = AttributedString()
            for (i, item) in items.enumerated() {
                var line = AttributedString("•  ")
                line.font = .system(size: 14)
                line.foregroundColor = Color.secondary
                a.append(line)
                var body = inline(item)
                body.font = .system(size: 14)
                a.append(body)
                if i < items.count - 1 {
                    var nl = AttributedString("\n")
                    nl.font = .system(size: 14)
                    a.append(nl)
                }
            }
            return a
        case let .numbered(items):
            var a = AttributedString()
            for (i, item) in items.enumerated() {
                var num = AttributedString("\(i + 1).  ")
                num.font = .system(size: 14)
                num.foregroundColor = Color.secondary
                a.append(num)
                var body = inline(item)
                body.font = .system(size: 14)
                a.append(body)
                if i < items.count - 1 {
                    var nl = AttributedString("\n")
                    nl.font = .system(size: 14)
                    a.append(nl)
                }
            }
            return a
        case let .quote(content):
            var a = inline(content)
            a.font = Font.system(size: 14).italic()
            a.foregroundColor = Color.secondary
            return a
        default:
            return nil
        }
    }

    @ViewBuilder private func blockView(_ block: MDBlock) -> some View {
        switch block {
        case let .heading(level, content):
            Text(inline(content))
                .font(.system(size: level <= 1 ? 17 : (level == 2 ? 15 : 13.5), weight: .bold))
                .padding(.top, 2)
        case let .paragraph(content):
            Text(inline(content)).font(.system(size: 14))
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

/// 回答阶段指示器：按下发送后立刻出现，让等待有明确语义
/// （检索本书 → 思考 → 开始出字）。
struct ThinkingIndicator: View {
    @Environment(ReaderState.self) private var reader
    @ObservedObject private var l10n = L10n.shared
    @State private var phase = 0
    private let timer = Timer.publish(every: 0.45, on: .main, in: .common).autoconnect()

    private var text: String {
        switch reader.aiStage {
        case .retrieving: return l10n.t("正在检索本书相关内容…")
        case .thinking, .answering: return l10n.t("正在思考…")
        case .idle: return l10n.t("准备回答…")
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(Color.secondary)
                        .frame(width: 4, height: 4)
                        .opacity(phase % 3 == i ? 0.95 : 0.28)
                }
            }
            .onReceive(timer) { _ in phase &+= 1 }

            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// 轻量图片查看窗：附件点开放大用（Esc / 关闭按钮退出）。
enum ViewerWindow {
    #if canImport(AppKit)
    private static var windows: [NSWindow] = []

    static func show(image: PlatformImage, title: String) {
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let maxW = screen.width * 0.8, maxH = screen.height * 0.8
        let size = image.size
        let scale = min(maxW / max(size.width, 1), maxH / max(size.height, 1), 3)
        let content = CGSize(width: max(320, size.width * scale), height: max(240, size.height * scale))

        let window = NSWindow(contentRect: CGRect(origin: .zero, size: content),
                             styleMask: [.titled, .closable, .resizable],
                             backing: .buffered, defer: false)
        window.title = title
        let imageView = NSImageView(image: image)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        window.contentView = imageView
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows.append(window)
        // 关掉后从数组里移除，避免窗口对象一直存活。
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                               object: window, queue: .main) { _ in
            windows.removeAll { $0 === window }
        }
    }
    #else
    static func show(image: PlatformImage, title: String) {}
    #endif
}
