import XCTest
import SwiftUI
import AppKit
@testable import LumoraUI
@testable import LumoraCore

/// 渲染虚拟页 deck（AI 导学连续长页）并做像素级检查：
/// 一张连续白纸（页与页之间没有间隙带）、文字干净、底部只有一个居中的提交按钮。
@MainActor
final class StudyDeckRenderTests: XCTestCase {

    private let center = StudyGuideCenter.shared
    private let state = ReaderState.shared
    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        center.installDeck(makeDeck(), pdfURL: tempDir.appendingPathComponent("book.pdf"))
    }

    override func tearDown() async throws {
        center.documentClosed()
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: Fixture (mirrors VirtualDeckTests)

    private func makeDeck() -> StudyGuideDoc {
        var cards: [StudyCard] = [
            StudyCard(kind: .preStudy, title: "第一章前 · 前置数学与推导训练",
                      prompt: "复习导数的定义：\n\n\\[ f'(x) = \\lim_{h \\to 0} \\frac{f(x+h)-f(x)}{h} \\]")
        ]
        cards.append(StudyCard(kind: .question, title: "梯度为零意味着什么？", level: 1,
                               chapter: "第 1 章", prompt: "下列哪一项正确？",
                               questionKind: .singleChoice,
                               choices: [StudyChoice(text: "局部极值的必要条件"),
                                         StudyChoice(text: "函数必然取最大值"),
                                         StudyChoice(text: "函数一定可微")],
                               correctIndex: 0))
        cards.append(StudyCard(kind: .question, title: "用一句话解释泰勒展开", level: 2,
                               chapter: "第 1 章", prompt: "请写下你的理解。",
                               questionKind: .shortAnswer))
        return StudyGuideDoc(bookFileName: "Lumora 示例文档.pdf", subject: "微积分",
                             isMathBook: true, firstChapterPage: 1, cards: cards,
                             generatedAt: "2026-01-01T00:00:00Z",
                             updatedAt: "2026-01-01T00:00:00Z")
    }

    // MARK: Render helpers

    private struct Bitmap {
        let pixels: [UInt8]
        let w: Int
        let h: Int
        func rgb(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let i = (y * w + x) * 4
            return (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
        }
        func lum(_ x: Int, _ y: Int) -> Int {
            let c = rgb(x, y)
            return (c.r + c.g + c.b) / 3
        }
        /// Contiguous row-bands of accent blue with a given minimum height —
        /// a filled button is one tall band, tinted text/borders are hairlines.
        func accentBands(minRows: Int = 30) -> [(top: Int, bottom: Int)] {
            var bands: [(Int, Int)] = []
            var start: Int? = nil
            for y in 0..<h {
                var blue = 0
                for x in stride(from: 0, to: w, by: 2) where isAccentBlue(x, y) { blue += 1 }
                if blue > 6 {
                    if start == nil { start = y }
                } else if let s = start {
                    if y - s >= minRows { bands.append((s, y - 1)) }
                    start = nil
                }
            }
            if let s = start, h - s >= minRows { bands.append((s, h - 1)) }
            return bands
        }

        /// Accent-blue pixel (the prominent button fill).
        func isAccentBlue(_ x: Int, _ y: Int) -> Bool {
            let c = rgb(x, y)
            return c.b > 140 && c.b > c.r + 40 && c.g > 60 && c.g < c.b
        }
    }

    /// Renders the deck at its logical page size (1x), so the internal layout is
    /// exactly what the reader shows.
    private func renderDeck(logical: CGSize = CGSize(width: 612, height: 1584),
                            saveAs name: String? = nil) throws -> Bitmap {
        // The deck now hugs its content, so the sheet is rendered on a white page
        // background — exactly like the injected virtual PDF page.
        let view = StudyDeckView(cardIDs: center.doc?.cards.map(\.id) ?? [])
            .frame(width: logical.width, height: logical.height)
            .background(Color.white)
            .environment(state)
        let host = NSHostingView(rootView: view)
        let frame = CGRect(origin: .zero, size: logical)
        host.frame = frame
        host.autoresizingMask = [.width, .height]
        host.layoutSubtreeIfNeeded()

        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let name, let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: "/tmp/\(name).png"))
        }

        let w = rep.pixelsWide, h = rep.pixelsHigh
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(try XCTUnwrap(rep.cgImage), in: CGRect(x: 0, y: 0, width: w, height: h))
        return Bitmap(pixels: pixels, w: w, h: h)
    }

    // MARK: 一张连续白纸，没有页间隙

    func testDeckIsOneContinuousWhiteSheet() throws {
        let bm = try renderDeck(saveAs: "deck_preview")

        var whiteRows = 0
        var grayRows: [Int] = []
        for y in 0..<bm.h {
            var white = 0, gray = 0
            for x in stride(from: 0, to: bm.w, by: 3) {
                let l = bm.lum(x, y)
                if l > 250 { white += 1 }
                if l >= 200 && l <= 246 { gray += 1 }
            }
            let samples = (bm.w + 2) / 3
            if white > Int(Double(samples) * 0.85) { whiteRows += 1 }
            if gray > Int(Double(samples) * 0.60) { grayRows.append(y) }
        }

        XCTAssertGreaterThan(whiteRows, bm.h / 2, "长页绝大部分是连续白纸")

        // A 16pt page gap would be a solid gray band ~32px tall; ignore the 1–2px
        // hairlines (page border, progress bar, choice outlines).
        var longestRun = 0, run = 0, previous = -10
        for y in grayRows {
            run = (y == previous + 1) ? run + 1 : 1
            longestRun = max(longestRun, run)
            previous = y
        }
        XCTAssertLessThan(longestRun, 8, "页与页之间不应出现灰色间隙带")
    }

    // MARK: 文字 + 唯一的居中提交按钮

    func testDeckShowsTextAndSingleSubmitButtonAtTheBottom() throws {
        let questions = center.doc?.questionCards ?? []
        center.updateAnswer(cardID: questions[0].id) { $0.selectedIndex = 0 }
        XCTAssertEqual(center.stagedAnswerCount, 1, "已作答 → 底部应出现提交按钮")

        let bm = try renderDeck(saveAs: "deck_preview_staged")

        var darkRows = 0
        for y in 0..<bm.h {
            var dark = 0
            for x in stride(from: 0, to: bm.w, by: 2) where bm.lum(x, y) < 140 { dark += 1 }
            if dark > 2 { darkRows += 1 }
        }
        XCTAssertGreaterThan(darkRows, 25, "题目与说明文字应可见")

        let bands = bm.accentBands()
        let button = try XCTUnwrap(bands.first, "提交按钮应渲染出来（实心强调色块）")

        var minX = bm.w, maxX = -1
        for y in button.top...button.bottom {
            for x in 0..<bm.w where bm.isAccentBlue(x, y) {
                minX = min(minX, x); maxX = max(maxX, x)
            }
        }

        // The button sits BELOW the last piece of question text and is centred.
        // 忽略位图最底下几行（cacheDisplay 的边界像素会偏暗）。
        var lastTextRow = 0
        for y in 0..<(bm.h - 10) {
            var textPixels = 0
            for x in stride(from: 0, to: bm.w, by: 2)
            where bm.lum(x, y) < 140 && !bm.isAccentBlue(x, y) { textPixels += 1 }
            if textPixels > 3 { lastTextRow = y }
        }
        XCTAssertGreaterThan(button.top, lastTextRow, "提交按钮在最后一道题之下")
        let centerX = Double(minX + maxX) / 2
        XCTAssertEqual(centerX, Double(bm.w) / 2, accuracy: Double(bm.w) * 0.08,
                       "提交按钮水平居中")
    }

    // MARK: 只有一个主按钮（不再每页一个）

    func testDeckHasExactlyOneProminentButton() throws {
        let questions = center.doc?.questionCards ?? []
        center.updateAnswer(cardID: questions[0].id) { $0.selectedIndex = 0 }
        let bm = try renderDeck(saveAs: "deck_single_button")

        XCTAssertEqual(bm.accentBands().count, 1,
                       "整份 deck 只有一个主按钮（提交 / 生成报告）")
    }

    // MARK: 长页以「最后一行字」为底（不留空白段）

    func testDeckReportsItsOwnContentHeight() throws {
        let questions = center.doc?.questionCards ?? []
        center.updateAnswer(cardID: questions[0].id) { $0.selectedIndex = 0 }

        final class Box { var height: CGFloat = 0 }
        let box = Box()
        let view = StudyDeckView(cardIDs: center.doc?.cards.map(\.id) ?? []) { h in
            box.height = max(box.height, h)
        }
        .frame(width: 612, height: 2200)     // 给足高度，deck 自己只占内容那么多
        .background(Color.white)
        .environment(state)

        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 612, height: 2200)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()

        XCTAssertGreaterThan(box.height, 300, "deck 应上报自己的内容高度（不能为 0）")
        XCTAssertLessThan(box.height, 1500,
                          "两题 + 前置的 deck 高度应紧凑（实测 \(box.height)），不应撑满整张长页")
    }

    // MARK: 全部作答后按钮变成「生成诊断报告」，位置不变

    func testActionButtonBecomesReportGenerationWhenAllAnswered() throws {
        let questions = center.doc?.questionCards ?? []
        center.updateAnswer(cardID: questions[0].id) { $0.selectedIndex = 0 }
        center.updateAnswer(cardID: questions[1].id) { $0.text = "用低阶项近似函数" }
        XCTAssertEqual(center.submitAll(), 2)
        XCTAssertTrue(center.canReport)

        let bm = try renderDeck()
        let bands = bm.accentBands()
        XCTAssertEqual(bands.count, 1, "全部作答后仍只有一个主按钮")
        let button = try XCTUnwrap(bands.first)
        XCTAssertGreaterThan(button.top, Int(Double(bm.h) * 0.30),
                             "生成报告按钮位于题目内容之后")

        var minX = bm.w, maxX = -1
        for y in button.top...button.bottom {
            for x in 0..<bm.w where bm.isAccentBlue(x, y) {
                minX = min(minX, x); maxX = max(maxX, x)
            }
        }
        XCTAssertEqual(Double(minX + maxX) / 2, Double(bm.w) / 2,
                       accuracy: Double(bm.w) * 0.08, "生成报告按钮居中")
    }
}
