import XCTest
import PDFKit
import AppKit
import CoreGraphics
@testable import LumoraCore

/// 性能基线测量：只打印数字、不做断言。
///
/// 目的是给「几百 MB 扫描版 PDF」这类真实场景找一个**可重复、可在 CI 跑**的
/// 代理指标：用合成 PDF 把「打开 / 全书索引 / 单页 OCR / 缩略图」几条链路
/// 各自的耗时量出来，优化前后跑同一套，就能看到真实收益，而不是凭感觉。
///
/// 跑法：`swift test --filter PerformanceBaselineTests`
/// 报告行格式：`[PERF] <指标> = <毫秒>`
@MainActor
final class PerformanceBaselineTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lumora-perf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: 1. 打开文档

    func testBaselineOpenScannedPDF() throws {
        let url = try writeScannedPDF(pageCount: 60)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0

        let ms = try timeMs {
            let doc = PDFDocument(url: url)
            XCTAssertEqual(doc?.pageCount, 60)
        }
        report("打开 60 页扫描 PDF（\(size / 1024) KB）", ms)
    }

    func testBaselineScannedDetection() throws {
        let url = try writeScannedPDF(pageCount: 60)
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let service = PDFKitDocumentService()
        service.document = doc

        let ms = try timeMs { _ = service.isScanned() }
        report("扫描版检测（读 3 页文本层）", ms)
    }

    // MARK: 2. 全书块索引

    func testBaselineChunkExtractionTextPDF() throws {
        let url = try writeTextPDF(pageCount: 60)
        let service = PDFKitDocumentService()

        let ms = try timeMs {
            let chunks = service.extractChunks(url: url)
            XCTAssertFalse(chunks.isEmpty)
        }
        report("块索引：60 页文本版", ms)
    }

    func testBaselineChunkExtractionScannedPDF() throws {
        let url = try writeScannedPDF(pageCount: 6)
        let service = PDFKitDocumentService()

        let ms = try timeMs { _ = service.extractChunks(url: url) }
        report("块索引：6 页扫描版（含逐页 OCR，按比例外推整本）", ms)
    }

    // MARK: 3. 单页渲染 + OCR

    func testBaselineSinglePageRender() throws {
        let url = try writeScannedPDF(pageCount: 6)
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(doc.page(at: 0))

        let ms = try timeMs { _ = OCRTextService.render(page) }
        report("单页 2000px 渲染", ms)
    }

    func testBaselineSinglePageOCR() throws {
        let url = try writeScannedPDF(pageCount: 3)
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let cg = try XCTUnwrap(OCRTextService.render(try XCTUnwrap(doc.page(at: 0))))

        let ms = try timeMs { _ = OCRTextService.recognizeText(cg) }
        report("单页 Vision OCR（accurate, 2000px）", ms)
    }

    // MARK: 4. 缩略图

    func testBaselineThumbnails() throws {
        let url = try writeScannedPDF(pageCount: 24)
        let doc = try XCTUnwrap(PDFDocument(url: url))

        let ms = try timeMs {
            for i in 0..<doc.pageCount {
                _ = doc.page(at: i)?.thumbnail(of: CGSize(width: 120, height: 170), for: .mediaBox)
            }
        }
        report("24 页侧边栏缩略图（PDFKit thumbnail）", ms)
    }

    // MARK: - 合成样本

    /// 扫描版：整页是一张位图，没有文本层 —— 和真实扫描书的特征一致。
    private func writeScannedPDF(pageCount: Int) throws -> URL {
        let url = tempDir.appendingPathComponent("scanned-\(pageCount).pdf")
        if FileManager.default.fileExists(atPath: url.path) { return url }

        let image = Self.scanLikeImage(width: 1240, height: 1754)
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        for _ in 0..<pageCount {
            ctx.beginPDFPage(nil)
            ctx.draw(image, in: mediaBox)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        try (data as Data).write(to: url)
        return url
    }

    private func writeTextPDF(pageCount: Int) throws -> URL {
        let url = tempDir.appendingPathComponent("text-\(pageCount).pdf")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let data = try XCTUnwrap(SampleDocumentFactory.makePDF(pageCount: pageCount))
        try data.write(to: url)
        return url
    }

    /// 一张「像扫描件」的位图：白底 + 灰色文字行，尺寸接近 A4@150dpi。
    private static func scanLikeImage(width: Int, height: Int) -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: width, height: height,
                            bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.97, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(gray: 0.25, alpha: 1))
        var y = height - 140
        while y > 140 {
            let lineWidth = CGFloat.random(in: 0.72...0.94) * CGFloat(width - 200)
            ctx.fill(CGRect(x: 100, y: CGFloat(y), width: lineWidth, height: 14))
            y -= 42
        }
        return ctx.makeImage()!
    }

    // MARK: - 计时

    private func timeMs(_ body: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    private func report(_ name: String, _ ms: Double) {
        print(String(format: "[PERF] %@ = %.1f ms", name, ms))
    }
}
