import Foundation

/// AI 回答的「复制 / 生成链接 / 下载」。
///
/// 生成链接沿用了 ChatGPT 的心智：点一下就得到一个**可以直接发出去**的链接。
/// 本产品没有服务端，所以这里生成一份**自包含的 HTML 快照**存到本地分享目录，
/// 再把 `file://` 链接写进剪贴板——对方（或未来的自己）双击就能看到排版好的
/// 问答页，公式、代码块、引用都保留。
public enum AiExportService {

    public enum ExportError: Error { case writeFailed(String) }

    // MARK: 目录

    public static var sharesDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Lumora/Shares", isDirectory: true)
    }

    // MARK: Markdown 导出（「下载当前」）

    /// 单个回答导出为 Markdown（含问题、引用来源、模型）。
    public static func markdown(question: String, message: AIMessage,
                                bookTitle: String) -> String {
        var out: [String] = []
        out.append("# \(bookTitle)")
        out.append("")
        out.append("> 导出自 Lumora · \(dateStamp())")
        out.append("")
        if let label = message.quoteLabel, !label.isEmpty {
            out.append("**引用来源**：\(label)")
            out.append("")
        }
        out.append("## 提问")
        out.append("")
        out.append(question)
        out.append("")
        out.append("## 回答")
        out.append("")
        out.append(message.content)
        if let model = message.model, !model.isEmpty {
            out.append("")
            out.append("---")
            out.append("")
            out.append("模型：\(model)")
        }
        return out.joined(separator: "\n")
    }

    /// 整段会话导出为 Markdown。
    public static func markdown(conversation: AIConversation, bookTitle: String) -> String {
        var out: [String] = ["# \(conversation.title)", ""]
        out.append("> \(bookTitle) · 导出自 Lumora · \(dateStamp())")
        out.append("")
        for message in conversation.messages {
            switch message.role {
            case .user:
                out.append("## 🧑 我")
                out.append("")
                if let label = message.quoteLabel, !label.isEmpty {
                    out.append("*引用：\(label)*")
                    out.append("")
                }
                out.append(message.content)
            case .assistant:
                out.append("## 🤖 助手")
                out.append("")
                out.append(message.content)
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    // MARK: 分享链接（自包含 HTML）

    /// 生成一份自包含 HTML 快照，返回可直接复制的 `file://` 链接。
    @discardableResult
    public static func shareHTML(question: String, message: AIMessage,
                                 bookTitle: String) throws -> URL {
        let html = renderHTML(question: question, message: message, bookTitle: bookTitle)
        try FileManager.default.createDirectory(at: sharesDirectory,
                                                withIntermediateDirectories: true)
        let name = "Lumora-\(safeFileStem(question))-\(Int(Date().timeIntervalSince1970)).html"
        let url = sharesDirectory.appendingPathComponent(name)
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw ExportError.writeFailed(error.localizedDescription)
        }
        return url
    }

    /// 把 Markdown 粗转成 HTML（标题/列表/代码块/粗体/行内代码/换行）。
    /// 只做分享所需的轻量转换，公式原样保留（浏览器里靠 MathJax 渲染）。
    public static func html(fromMarkdown md: String) -> String {
        var out: [String] = []
        var inCode = false
        var inList = false

        func closeList() {
            if inList { out.append("</ul>"); inList = false }
        }

        for rawLine in md.components(separatedBy: "\n") {
            let line = rawLine
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if inCode {
                    out.append("</code></pre>")
                    inCode = false
                } else {
                    closeList()
                    out.append("<pre><code>")
                    inCode = true
                }
                continue
            }
            if inCode {
                out.append(escape(line))
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                closeList()
                continue
            }
            if trimmed.hasPrefix("### ") {
                closeList(); out.append("<h3>\(inlineHTML(String(trimmed.dropFirst(4))))</h3>")
            } else if trimmed.hasPrefix("## ") {
                closeList(); out.append("<h2>\(inlineHTML(String(trimmed.dropFirst(3))))</h2>")
            } else if trimmed.hasPrefix("# ") {
                closeList(); out.append("<h1>\(inlineHTML(String(trimmed.dropFirst(2))))</h1>")
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("• ") {
                if !inList { out.append("<ul>"); inList = true }
                out.append("<li>\(inlineHTML(String(trimmed.dropFirst(2))))</li>")
            } else if let m = trimmed.range(of: "^\\d+\\.\\s", options: .regularExpression) {
                if !inList { out.append("<ul>"); inList = true }
                out.append("<li>\(inlineHTML(String(trimmed[m.upperBound...])))</li>")
            } else if trimmed.hasPrefix("> ") {
                closeList()
                out.append("<blockquote>\(inlineHTML(String(trimmed.dropFirst(2))))</blockquote>")
            } else {
                closeList()
                out.append("<p>\(inlineHTML(trimmed))</p>")
            }
        }
        closeList()
        if inCode { out.append("</code></pre>") }
        return out.joined(separator: "\n")
    }

    private static func inlineHTML(_ text: String) -> String {
        var s = escape(text)
        // **bold**
        s = s.replacingOccurrences(of: "\\*\\*(.+?)\\*\\*", with: "<strong>$1</strong>",
                                   options: .regularExpression)
        // `code`
        s = s.replacingOccurrences(of: "`([^`]+)`", with: "<code>$1</code>",
                                   options: .regularExpression)
        return s
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    public static func renderHTML(question: String, message: AIMessage, bookTitle: String) -> String {
        let body = html(fromMarkdown: message.content)
        let quote: String = {
            guard let label = message.quoteLabel, !label.isEmpty else { return "" }
            return "<p class=\"quote\">引用来源：\(escape(label))</p>"
        }()
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(bookTitle)) · Lumora</title>
        <style>
          body { margin:0; background:#f7f7f8; color:#1a1a1a;
                 font: 16px/1.7 -apple-system, "SF Pro Text", "PingFang SC", sans-serif; }
          .page { max-width: 760px; margin: 40px auto; background:#fff; border-radius:18px;
                  padding: 40px 44px; box-shadow: 0 8px 40px rgba(0,0,0,.08); }
          .brand { font-size: 12px; letter-spacing: 1.4px; text-transform: uppercase;
                   color:#8a8a8f; margin-bottom: 18px; }
          h1 { font-size: 24px; margin: 0 0 6px; }
          h2 { font-size: 18px; margin: 28px 0 8px; }
          h3 { font-size: 16px; margin: 22px 0 6px; }
          .q { background:#f2f4f7; border-radius: 12px; padding: 14px 16px; margin: 18px 0 26px; }
          .q .label { font-size: 12px; color:#6b6b70; margin-bottom: 6px; }
          blockquote { margin: 12px 0; padding: 8px 14px; border-left: 3px solid #d6d6db;
                       color:#55555c; }
          pre { background:#f6f8fa; border-radius: 10px; padding: 14px; overflow:auto;
                font-size: 13.5px; }
          code { font-family: "SF Mono", ui-monospace, Menlo, monospace; }
          li { margin: 4px 0; }
          .quote { font-size: 13px; color:#6b6b70; margin: 0 0 8px; }
          .foot { margin-top: 34px; padding-top: 14px; border-top: 1px solid #ececef;
                  font-size: 12px; color:#9a9aa0; }
        </style>
        </head>
        <body>
        <div class="page">
          <div class="brand">Lumora · AI 问答分享</div>
          <h1>\(escape(bookTitle))</h1>
          <div class="q">
            <div class="label">提问</div>
            <div>\(escape(question))</div>
          </div>
          \(quote)
          <article>
        \(body)
          </article>
          <div class="foot">
            由 Lumora 导出 · \(escape(dateStamp()))\(message.model.map { " · 模型 \(escape($0))" } ?? "")
          </div>
        </div>
        </body>
        </html>
        """
    }

    public static func safeFileStem(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = cleaned.isEmpty ? "answer" : String(cleaned.prefix(24))
        return stem.isEmpty ? "answer" : stem
    }

    public static func dateStamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: Date())
    }
}
