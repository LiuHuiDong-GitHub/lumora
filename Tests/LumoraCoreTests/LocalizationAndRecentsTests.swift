import XCTest
@testable import LumoraCore

@MainActor
final class LocalizationTests: XCTestCase {

    override func setUp() async throws {
        L10n.shared.language = .zh
    }

    override func tearDown() async throws {
        L10n.shared.language = .zh
    }

    func testChineseReturnsSourceString() {
        L10n.shared.language = .zh
        XCTAssertEqual(L10n.shared.t("打开 PDF…"), "打开 PDF…")
        XCTAssertFalse(L10n.shared.isEnglish)
    }

    func testEnglishTranslatesKnownKeys() {
        L10n.shared.language = .en
        XCTAssertTrue(L10n.shared.isEnglish)
        XCTAssertEqual(L10n.shared.t("打开 PDF…"), "Open PDF…")
        XCTAssertEqual(L10n.shared.t("打开最近 PDF"), "Open Recent PDF")
        XCTAssertEqual(L10n.shared.t("手写标注"), "Ink Annotation")
        XCTAssertEqual(L10n.shared.t("笔迹颜色"), "Ink Color")
        XCTAssertEqual(L10n.shared.t("文字大小"), "Text Size")
        XCTAssertEqual(L10n.shared.t("红色"), "Red")
    }

    func testUnknownStringFallsBackToSource() {
        L10n.shared.language = .en
        XCTAssertEqual(L10n.shared.t("未登记的新文案"), "未登记的新文案")
    }

    func testLanguageIsPersisted() {
        L10n.shared.language = .en
        XCTAssertEqual(UserDefaults.standard.string(forKey: "appLanguage"), "en")
        L10n.shared.language = .zh
        XCTAssertEqual(UserDefaults.standard.string(forKey: "appLanguage"), "zh")
    }
}

@MainActor
final class RecentDocumentsTests: XCTestCase {

    override func setUp() async throws {
        RecentDocuments.shared.clear()
    }

    override func tearDown() async throws {
        RecentDocuments.shared.clear()
    }

    func testRecordDeduplicatesAndKeepsMostRecentFirst() {
        let a = URL(fileURLWithPath: "/tmp/a.pdf")
        let b = URL(fileURLWithPath: "/tmp/b.pdf")
        RecentDocuments.shared.record(a)
        RecentDocuments.shared.record(b)
        XCTAssertEqual(RecentDocuments.shared.urls.map(\.lastPathComponent), ["b.pdf", "a.pdf"])

        // Re-opening A moves it to the top instead of duplicating it.
        RecentDocuments.shared.record(a)
        XCTAssertEqual(RecentDocuments.shared.urls.map(\.lastPathComponent), ["a.pdf", "b.pdf"])
    }

    func testClearRemovesAll() {
        RecentDocuments.shared.record(URL(fileURLWithPath: "/tmp/x.pdf"))
        RecentDocuments.shared.clear()
        XCTAssertTrue(RecentDocuments.shared.urls.isEmpty)
    }

    func testExistingFiltersMissingFiles() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lumora-recent-\(UUID().uuidString).pdf")
        try Data("pdf".utf8).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        RecentDocuments.shared.record(tmp)
        RecentDocuments.shared.record(URL(fileURLWithPath: "/tmp/definitely-missing-\(UUID()).pdf"))
        XCTAssertEqual(RecentDocuments.shared.urls.count, 2)
        XCTAssertEqual(RecentDocuments.shared.existing.count, 1)
    }
}
