import XCTest
import PDFKit
import AppKit
@testable import LumoraCore

/// 侧边栏缩略图的三级缓存：内存 → 磁盘 → 现渲染。
@MainActor
final class ThumbnailCacheTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lumora-thumbs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        ThumbnailProvider.shared.clear()
    }

    override func tearDown() async throws {
        ThumbnailProvider.shared.clear()
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// 渲染过的缩略图应落到磁盘上，重开一本书时不必重算。
    func testThumbnailIsPersistedToDisk() async throws {
        let url = try writePDF(pageCount: 3)
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let size = CGSize(width: 120, height: 170)

        let image = await fetch(page: 1, size: size, doc: doc)
        XCTAssertNotNil(image, "应能渲染出缩略图")

        let pngs = (try? FileManager.default.contentsOfDirectory(
            at: ThumbnailProvider.shared.diskCacheDirectory,
            includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "png" } ?? []
        XCTAssertFalse(pngs.isEmpty, "缩略图应写入磁盘缓存目录")
    }

    /// 清掉内存缓存（模拟退出重开）后，仍能拿到缩略图 —— 这次来自磁盘。
    func testThumbnailSurvivesMemoryEviction() async throws {
        let url = try writePDF(pageCount: 3)
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let size = CGSize(width: 120, height: 170)

        _ = await fetch(page: 2, size: size, doc: doc)
        ThumbnailProvider.shared.clear()
        XCTAssertNil(ThumbnailProvider.shared.cached(2, size: size), "内存缓存应已清空")

        let again = await fetch(page: 2, size: size, doc: doc)
        XCTAssertNotNil(again, "磁盘缓存命中后仍应有缩略图")
    }

    /// 内存缓存命中时不应再走后台队列（同步返回）。
    func testMemoryCacheHitsSynchronously() async throws {
        let url = try writePDF(pageCount: 2)
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let size = CGSize(width: 100, height: 140)

        _ = await fetch(page: 1, size: size, doc: doc)
        let hit = ThumbnailProvider.shared.cached(1, size: size)
        XCTAssertNotNil(hit, "内存里应已有该缩略图")
    }

    // MARK: - 工具

    private func fetch(page: Int, size: CGSize, doc: PDFDocument) async -> PlatformImage? {
        await withCheckedContinuation { continuation in
            ThumbnailProvider.shared.image(page: page, size: size, document: doc) { image in
                continuation.resume(returning: image)
            }
        }
    }

    private func writePDF(pageCount: Int) throws -> URL {
        let url = tempDir.appendingPathComponent("thumbs-\(pageCount).pdf")
        let data = try XCTUnwrap(SampleDocumentFactory.makePDF(pageCount: pageCount))
        try data.write(to: url)
        return url
    }
}
