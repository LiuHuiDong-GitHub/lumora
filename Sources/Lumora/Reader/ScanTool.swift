import Foundation
import AppKit
import PDFKit
import LumoraCore

/// Headless self-test hook.
///   LUMORA_SCAN=<scanned.pdf> [LUMORA_MAXPAGES=n]
///     → run real Vision OCR + DeepSeek outline cleanup, print JSON, exit.
final class ScanTool {
    static func runIfRequested() {
        if ProcessInfo.processInfo.environment["LUMORA_AI_TEST"] != nil {
            Task { @MainActor in
                let start = Date()
                var firstDelta: TimeInterval?
                var acc = ""
                do {
                    for try await delta in AIService.shared.streamChat(prompt: "用一句话说明什么是监督学习。") {
                        if firstDelta == nil {
                            firstDelta = Date().timeIntervalSince(start)
                            print(String(format: "AI_TTFT: %.2fs", firstDelta!))
                        }
                        acc += delta
                    }
                } catch {
                    print("AI_ERROR: \(error)")
                }
                print(String(format: "AI_TOTAL: %.2fs model=%@", Date().timeIntervalSince(start),
                             AIService.shared.chatModel))
                print("AI_ANSWER: \(acc)")
                NSApplication.shared.terminate(0)
            }
            return
        }
        if ProcessInfo.processInfo.environment["LUMORA_OUTLINE_TEST"] != nil {
            Task { @MainActor in
                let entries = [(title: "第一章 绪论", printedPage: 1),
                               (title: "第一章  绪论", printedPage: 1),
                               (title: "1.1 拉普拉斯变换", printedPage: 12),
                               (title: "第二童 频域分析", printedPage: 40),
                               (title: "参考文献", printedPage: 88)]
                let res = await AIService.shared.organizeScannedOutline(entries: entries)
                if let res {
                    func dump(_ nodes: [[String: Any]], indent: Int) {
                        for n in nodes {
                            let title = n["title"] as? String ?? "?"
                            let page = n["page"] as? Int ?? 0
                            print(String(repeating: "  ", count: indent) + "\(page)\t\(title)")
                            if let kids = n["children"] as? [[String: Any]] {
                                dump(kids, indent: indent + 1)
                            }
                        }
                    }
                    dump(res, indent: 0)
                } else {
                    print("OUTLINE_FAILED")
                }
                NSApplication.shared.terminate(0)
            }
            return
        }
        if ProcessInfo.processInfo.environment["LUMORA_CROP_TEST"] != nil {
            Task { @MainActor in
                guard let data = SampleDocumentFactory.makePDF(pageCount: 2),
                      let doc = PDFDocument(data: data) else {
                    print("CROP_FAIL load"); NSApplication.shared.terminate(1); return
                }
                let svc = PDFKitDocumentService()
                svc.document = doc
                let stroke = Stroke(points: [Point(x: 0.1, y: 0.2), Point(x: 0.6, y: 0.5)],
                                    colorHex: "#007AFF", lineWidth: 2)
                let ann = Annotation(pageNumber: 1, kind: .ink, strokes: [stroke],
                                     anchor: Point(x: 0.1, y: 0.2), createdAt: "")
                if let img = svc.annotationCropImage(ann) {
                    print("CROP_OK \(Int(img.size.width))x\(Int(img.size.height))")
                    NSApplication.shared.terminate(0)
                } else {
                    print("CROP_FAIL nil")
                    NSApplication.shared.terminate(1)
                }
            }
            return
        }
        if let queries = ProcessInfo.processInfo.environment["LUMORA_SEARCH"],
           let path = ProcessInfo.processInfo.environment["LUMORA_SCAN"] {
            let maxPages = ProcessInfo.processInfo.environment["LUMORA_MAXPAGES"].flatMap(Int.init)
            Task.detached(priority: .userInitiated) {
                let svc = PDFKitDocumentService()
                guard svc.load(url: URL(fileURLWithPath: path)), let doc = svc.document else {
                    print("SEARCH_FAIL load"); exit(1)
                }
                let maxPages = ProcessInfo.processInfo.environment["LUMORA_MAXPAGES"].flatMap(Int.init)
                let limit = maxPages.map { max(1, min($0, doc.pageCount)) } ?? doc.pageCount
                var map: [Int: String] = [:]
                for i in 0..<limit {
                    guard let page = doc.page(at: i), let cg = OCRTextService.render(page) else { continue }
                    map[i] = OCRTextService.recognizeText(cg)
                }
                print("OCR pages indexed: \(map.count)/\(doc.pageCount), limit=\(limit)")
                for q in queries.split(separator: ",").map(String.init) {
                    let res = OCRTextService.shared.search(q, in: map, scope: .allPages, currentPage: 1)
                    let pages = res.map { String($0.pageNumber) }.joined(separator: ",")
                    print("SEARCH \(q): count=\(res.count) pages=[\(pages)]")
                }
                exit(0)
            }
            return
        }
        if let studyPath = ProcessInfo.processInfo.environment["LUMORA_STUDY"] {
            Task { @MainActor in
                await Self.studyTest(path: studyPath)
                NSApplication.shared.terminate(0)
            }
            return
        }
        guard let path = ProcessInfo.processInfo.environment["LUMORA_SCAN"] else { return }
        let maxPages = ProcessInfo.processInfo.environment["LUMORA_MAXPAGES"].flatMap(Int.init)
        Task { @MainActor in
            do {
                let result = try await Self.scan(path: path, maxPages: maxPages)
                let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted])
                print(String(decoding: data, as: UTF8.self))
                NSApplication.shared.terminate(0)
            } catch {
                print("[scan error] \(error)")
                NSApplication.shared.terminate(1)
            }
        }
    }

    static func scan(path: String, maxPages: Int?) async throws -> [String: Any] {
        let service = PDFKitDocumentService()
        guard service.load(url: URL(fileURLWithPath: path)), let doc = service.document else {
            throw NSError(domain: "ScanTool", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法打开 PDF"])
        }
        let scanned = service.isScanned()
        var outline: [[String: Any]] = []

        if ProcessInfo.processInfo.environment["LUMORA_DUMP"] == "1" {
            let from = ProcessInfo.processInfo.environment["LUMORA_FROMPAGE"].flatMap(Int.init) ?? 0
            let dump = OCRService.shared.debugLines(document: doc, fromPage: from,
                                                    maxPages: maxPages ?? 6)
            for page in dump.keys.sorted() {
                print("--- page \(page) ---")
                for line in dump[page] ?? [] { print(line) }
            }
            NSApplication.shared.terminate(0)
        }

        if scanned {
            let items: [OutlineItem] = await withCheckedContinuation { cont in
                OCRService.shared.extractScannedOutline(pdfURL: URL(fileURLWithPath: path), maxPages: maxPages) { _ in
                } completion: { items in
                    cont.resume(returning: items ?? [])
                }
            }
            outline = items.map { Self.jsonNode($0) }
        } else {
            outline = service.buildOutline().map { Self.jsonNode($0) }
        }

        return ["path": path, "isScanned": scanned, "pageCount": doc.pageCount, "outline": outline]
    }

    /// Recursively serialize an outline node (so nested children are visible).
    static func jsonNode(_ item: OutlineItem) -> [String: Any] {
        var dict: [String: Any] = ["page": item.pageNumber, "title": item.title]
        if !item.children.isEmpty {
            dict["children"] = item.children.map { Self.jsonNode($0) }
        }
        return dict
    }

    /// Headless AI 导学 self-test: detection → generation → report.
    static func studyTest(path: String) async {
        let service = PDFKitDocumentService()
        guard service.load(url: URL(fileURLWithPath: path)), let doc = service.document else {
            print("STUDY_FAIL load"); return
        }
        let scanned = service.isScanned()
        var outline: [OutlineItem] = []
        if scanned {
            outline = await withCheckedContinuation { cont in
                OCRService.shared.extractScannedOutline(pdfURL: URL(fileURLWithPath: path), maxPages: 12) { _ in
                } completion: { cont.resume(returning: $0 ?? []) }
            }
        } else {
            outline = service.buildOutline()
        }
        func flat(_ items: [OutlineItem], _ depth: Int) -> [(Int, String, Int)] {
            var r: [(Int, String, Int)] = []
            for i in items { r.append((depth, i.title, i.pageNumber)); r += flat(i.children, depth + 1) }
            return r
        }
        let rows = flat(outline, 0)
        let lines = rows.map { String(repeating: "  ", count: min($0.0, 2)) + "\($0.1)（p\($0.2)）" }
        let firstPage = outline.first?.pageNumber ?? 1
        var sample = ""
        let start = max(0, firstPage - 1), end = min(doc.pageCount, start + 3)
        if start < end {
            sample = (start..<end).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
        }
        let ctx = StudyBookContext(fileName: URL(fileURLWithPath: path).lastPathComponent,
                                   pageCount: doc.pageCount, isScanned: scanned,
                                   firstChapterPage: firstPage, outlineLines: lines,
                                   sampleText: sample)
        print("STUDY context outline=\(rows.count) sampleChars=\(sample.count) scanned=\(scanned)")
        guard let v = await AIService.shared.detectMathBook(context: ctx) else {
            print("STUDY detect FAILED"); return
        }
        print("STUDY detect isMathBook=\(v.isMathBook) subject=\(v.subject) reason=\(v.reason)")
        guard ProcessInfo.processInfo.environment["LUMORA_STUDY_GEN"] == "1" else { return }
        guard let g = await AIService.shared.generateStudyQuestions(context: ctx.serialized()) else {
            print("STUDY gen FAILED"); return
        }
        print("STUDY gen subject=\(g.subject) count=\(g.cards.count)")
        for c in g.cards {
            print("  L\(c.level) \(c.questionKind?.rawValue ?? "") | \(c.title) | choices=\(c.choices.count)")
        }
        guard ProcessInfo.processInfo.environment["LUMORA_STUDY_REPORT"] == "1" else { return }
        var qa = ""
        for (i, c) in g.cards.enumerated() {
            qa += "Q\(i + 1) \(c.title)：用户作答(模拟) 部分正确；使用提示0\n"
        }
        guard let r = await AIService.shared.generateStudyReport(context: ctx.serialized(), qa: qa) else {
            print("STUDY report FAILED"); return
        }
        print("STUDY report chars=\(r.report.count) preStudyChars=\(r.preStudy.count)")
        print("--- report head ---\n\(r.report.prefix(500))")
        print("--- preStudy head ---\n\(r.preStudy.prefix(300))")
    }
}
