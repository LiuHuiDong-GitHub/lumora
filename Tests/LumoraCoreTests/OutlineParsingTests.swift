import XCTest
@testable import LumoraCore

/// Pure-logic tests for OCR heading detection, mirroring the private rules in
/// `OCRService` so they can be validated without running Vision/network.
final class OutlineParsingTests: XCTestCase {
    func testChapterPatternMatching() {
        let headings = ["第一章 绪论", "第 3 章 频域分析", "2.1 拉普拉斯变换",
                        "附录 A 矩阵", "参考文献", "第4节 小结"]
        for h in headings {
            XCTAssertTrue(TrueHeadingMatcher.matches(h), "should match: \(h)")
        }
    }

    func testRejectsNoiseLines() {
        let noise = ["12", "第 1 页", "ACME", "。", "2024"]
        for n in noise {
            XCTAssertFalse(TrueHeadingMatcher.matches(n), "should reject: \(n)")
        }
    }

    func testLevelInference() {
        XCTAssertEqual(TrueHeadingMatcher.level("第一章 绪论"), 0)
        XCTAssertEqual(TrueHeadingMatcher.level("2.1 拉普拉斯变换"), 1)
    }
}

/// Mirror of the private heuristics in `OCRService` (kept in sync).
enum TrueHeadingMatcher {
    static let patterns: [NSRegularExpression] = [
        "^第\\s*[0-9一二三四五六七八九十百零〇]+\\s*[章篇部编]",
        "^第\\s*[0-9一二三四五六七八九十百零〇]+\\s*节",
        "^[0-9]{1,2}(\\.[0-9]{1,2}){0,3}\\s*[\\p{Han}A-Za-z]",
        "^(附录|前言|序言|序|目录|引言|结语|后记|参考文献|致谢|索引)"
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func matches(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3, trimmed.count <= 40 else { return false }
        let cjk = trimmed.unicodeScalars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }.count
        guard cjk >= 2 else { return false }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        return patterns.contains { $0.firstMatch(in: trimmed, range: range) != nil }
    }

    static func level(_ title: String) -> Int {
        let sub = try? NSRegularExpression(pattern: "^[0-9]+\\.[0-9]+")
        let r = NSRange(title.startIndex..<title.endIndex, in: title)
        if sub?.firstMatch(in: title, range: r) != nil { return 1 }
        if title.hasPrefix("第") && title.contains("节") { return 1 }
        return 0
    }
}
