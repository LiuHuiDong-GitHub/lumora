import XCTest
@testable import LumoraCore

/// Tests for the TOC-page flow: entry parsing (both Vision layouts),
/// TOC-page detection, hierarchy building and page-offset conversion.
final class DirectoryParsingTests: XCTestCase {

    // MARK: Entry parsing

    func testParsesTitleAndPrintedPage() throws {
        let lines = [
            "第一章 绪论 ............ 1",
            "2.1 拉普拉斯变换 ......... 12",
            "参考文献 ............... 88",
        ]
        let entries = try XCTUnwrap(OCRService.parseDirectoryLines(lines, pdfPage: 2))
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].title, "第一章 绪论")
        XCTAssertEqual(entries[0].printedPage, 1)
        XCTAssertEqual(entries[0].pdfPage, 2)
        XCTAssertEqual(entries[1].title, "2.1 拉普拉斯变换")
        XCTAssertEqual(entries[1].printedPage, 12)
        XCTAssertEqual(entries[2].title, "参考文献")
        XCTAssertEqual(entries[2].printedPage, 88)
    }

    /// Vision often emits the page number as its own row; it must attach to the
    /// preceding title row.
    func testAttachesStandalonePageNumberRow() throws {
        let lines = ["第一章 绪论", "7"]
        let entries = try XCTUnwrap(OCRService.parseDirectoryLines(lines, pdfPage: 1))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].title, "第一章 绪论")
        XCTAssertEqual(entries[0].printedPage, 7)
    }

    func testRejectsNonEntryLines() {
        let lines = [
            "第 6 页",               // bare page number alone
            "2024-12-14",          // date
            "Lumora 示例文档",     // plain title without page number
            "                      ",
        ]
        XCTAssertNil(OCRService.parseDirectoryLines(lines, pdfPage: 1))
    }

    // MARK: TOC page detection

    func testDetectsDirectoryPage() {
        let tocPage = [
            "目录",
            "第一章 绪论 ...... 1",
            "2.1 拉普拉斯变换 ... 12",
            "参考文献 ........... 88",
        ]
        XCTAssertTrue(OCRService.isDirectoryPage(tocPage))

        let normalPage = [
            "机器学习是一种利用数据的方法。",
            "它可以分为监督学习和无监督学习。",
            "常见算法有线性回归、决策树等。",
        ]
        XCTAssertFalse(OCRService.isDirectoryPage(normalPage))
    }

    func testDetectsTocPageWithoutNumberSuffixes() {
        // Rows whose numbers landed on separate lines still count as a TOC page.
        let page = ["第一章 绪论", "1.1 背景与意义", "1.2 本书结构", "第二章 控制系统建模"]
        XCTAssertTrue(OCRService.isDirectoryPage(page))
    }

    // MARK: Hierarchy building

    func testBuildsHierarchyByNumbering() {
        let entries = [
            OCRService.DirectoryEntry(title: "第一章 绪论", printedPage: 1, pdfPage: 1),
            OCRService.DirectoryEntry(title: "1.1 背景", printedPage: 2, pdfPage: 1),
            OCRService.DirectoryEntry(title: "1.1.1 历史", printedPage: 3, pdfPage: 1),
            OCRService.DirectoryEntry(title: "1.2 方法", printedPage: 5, pdfPage: 2),
            OCRService.DirectoryEntry(title: "第二章 相关工作", printedPage: 8, pdfPage: 3),
        ]
        let offset = 3 // printed page 1 -> real PDF page 4
        let roots = OCRService.buildOutlineTree(entries: entries, offset: offset)

        XCTAssertEqual(roots.count, 2)
        XCTAssertEqual(roots[0].title, "第一章 绪论")
        XCTAssertEqual(roots[0].level, 0)
        XCTAssertEqual(roots[0].pageNumber, 4)   // 1 + offset
        XCTAssertEqual(roots[0].children.count, 2)

        let ch1sec1 = roots[0].children.first
        XCTAssertEqual(ch1sec1?.title, "1.1 背景")
        XCTAssertEqual(ch1sec1?.level, 1)
        XCTAssertEqual(ch1sec1?.pageNumber, 5)   // 2 + offset
        XCTAssertEqual(ch1sec1?.children.count, 1)

        let sec1sub1 = ch1sec1?.children.first
        XCTAssertEqual(sec1sub1?.title, "1.1.1 历史")
        XCTAssertEqual(sec1sub1?.level, 2)
        XCTAssertEqual(sec1sub1?.pageNumber, 6)  // 3 + offset

        XCTAssertEqual(roots[1].title, "第二章 相关工作")
        XCTAssertEqual(roots[1].level, 0)
        XCTAssertEqual(roots[1].pageNumber, 11)  // 8 + offset
    }

    func testHierarchyWithChineseChapterLabels() {
        let entries = [
            OCRService.DirectoryEntry(title: "第一章 绪论", printedPage: 1, pdfPage: 1),
            OCRService.DirectoryEntry(title: "第一节 基本概念", printedPage: 3, pdfPage: 1),
            OCRService.DirectoryEntry(title: "第二节 相关算法", printedPage: 7, pdfPage: 2),
        ]
        let roots = OCRService.buildOutlineTree(entries: entries, offset: 0)
        XCTAssertEqual(roots.count, 1)
        XCTAssertEqual(roots[0].children.count, 2)
        XCTAssertEqual(roots[0].children[0].level, 1)
        XCTAssertEqual(roots[0].children[1].level, 1)
    }

    func testOrphanSubsectionBecomesRoot() {
        // A subsection with no preceding chapter must not vanish.
        let entries = [
            OCRService.DirectoryEntry(title: "1.1 背景", printedPage: 2, pdfPage: 1),
        ]
        let roots = OCRService.buildOutlineTree(entries: entries, offset: 0)
        XCTAssertEqual(roots.count, 1)
        XCTAssertEqual(roots[0].title, "1.1 背景")
    }

    // MARK: Page offset

    func testOffsetComputation() {
        let entries = [
            OCRService.DirectoryEntry(title: "第一章 绪论", printedPage: 1, pdfPage: 4),
            OCRService.DirectoryEntry(title: "第二章 模型", printedPage: 10, pdfPage: 4),
        ]
        // TOC lives on PDF page 4, first content PDF page is 5, min printed page is 1
        // -> offset = 5 - 1 = 4
        XCTAssertEqual(OCRService.computeOffset(from: entries), 4)
    }

    func testOffsetWithRomanFrontMatter() {
        let entries = [
            OCRService.DirectoryEntry(title: "第一章 绪论", printedPage: 1, pdfPage: 12),
        ]
        // TOC page 12 -> content page 13, min printed 1 -> offset 12
        XCTAssertEqual(OCRService.computeOffset(from: entries), 12)
    }

    func testEmptyEntries() {
        XCTAssertEqual(OCRService.buildOutlineTree(entries: [], offset: 0).count, 0)
        XCTAssertEqual(OCRService.computeOffset(from: []), 0)
    }

    // MARK: Clamping

    func testClampTreeKeepsPagesInRange() {
        let entries = [
            OCRService.DirectoryEntry(title: "第一章 绪论", printedPage: 88, pdfPage: 2),
            OCRService.DirectoryEntry(title: "1.1 背景", printedPage: 200, pdfPage: 2),
        ]
        let tree = OCRService.buildOutlineTree(entries: entries, offset: 3)
        XCTAssertEqual(tree[0].pageNumber, 91)
        let clamped = OCRService.clampTree(tree, maxPage: 5)
        XCTAssertEqual(clamped[0].pageNumber, 5)
        XCTAssertEqual(clamped[0].children[0].pageNumber, 5)
    }
}
