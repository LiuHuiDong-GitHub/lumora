import XCTest
import PDFKit
import AppKit
import CoreGraphics
@testable import LumoraCore

/// 整本索引的性能契约：优先页先完成、二次索引吃缓存、绝不重复 OCR 同一页。
final class OcrIndexSchedulingTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lumora-ocr-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// 用户正看的那几页必须排在最前面：翻到第 8 页时「本页搜索」应该马上能用。
    func testIndexCompletesPriorityPagesFirst() throws {
        let url = try writeScannedPDF(pageCount: 8)
        let priority = [7, 3]

        let lock = NSLock()
        var order: [Int] = []
        let map = OCRTextService.shared.index(
            url: url, existing: [:], priorityPages: priority,
            isCancelled: { false },
            onPage: { page, _ in
                lock.lock(); order.append(page); lock.unlock()
            },
            progress: { _ in })

        XCTAssertEqual(map.count, 8, "8 页都应该 OCR 完")
        let head = Set(order.prefix(priority.count))
        XCTAssertEqual(head, Set(priority),
                       "前 \(priority.count) 个完成的应是指定优先页，实际顺序 \(order)")
    }

    /// 已缓存的页不该再被识别（第二次索引几乎免费）。
    func testIndexSkipsPagesAlreadyCached() throws {
        let url = try writeScannedPDF(pageCount: 4)
        _ = OCRTextService.shared.index(url: url, existing: [:], isCancelled: { false },
                                        onPage: { _, _ in }, progress: { _ in })

        var recognized: [Int] = []
        let map = OCRTextService.shared.index(
            url: url, existing: [:], isCancelled: { false },
            onPage: { page, _ in recognized.append(page) }, progress: { _ in })

        XCTAssertTrue(recognized.isEmpty, "缓存已覆盖全部页时不该再跑 OCR，实际 \(recognized)")
        XCTAssertEqual(map.count, 4)
    }

    /// chunk 索引与逐页 OCR 共用同一份磁盘缓存：扫描书第二次打开不该重跑 OCR。
    func testChunkExtractionReusesOcrCache() throws {
        let url = try writeScannedPDF(pageCount: 4)
        let service = PDFKitDocumentService()

        let firstStart = DispatchTime.now().uptimeNanoseconds
        let first = service.extractChunks(url: url)
        let firstMs = Double(DispatchTime.now().uptimeNanoseconds - firstStart) / 1_000_000

        let secondStart = DispatchTime.now().uptimeNanoseconds
        let second = service.extractChunks(url: url)
        let secondMs = Double(DispatchTime.now().uptimeNanoseconds - secondStart) / 1_000_000

        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(first.count, second.count, "第二次索引应产出同样的 chunks")
        print(String(format: "[PERF] chunk 索引 首次 %.1f ms / 复用缓存 %.1f ms", firstMs, secondMs))
        XCTAssertLessThan(secondMs, firstMs * 0.6,
                          "复用 OCR 缓存后应明显更快（首次 \(firstMs) ms，第二次 \(secondMs) ms）")
    }

    /// 取消要能真的停下来，不能把 500 页跑完才返回。
    func testIndexStopsWhenCancelled() throws {
        let url = try writeScannedPDF(pageCount: 20)
        let map = OCRTextService.shared.index(
            url: url, existing: [:], isCancelled: { true },
            onPage: { _, _ in }, progress: { _ in })
        XCTAssertTrue(map.isEmpty, "一开始就取消不该产出任何页文本")
    }

    // MARK: - 样本

    private func writeScannedPDF(pageCount: Int) throws -> URL {
        let url = tempDir.appendingPathComponent("scan-\(pageCount).pdf")
        if FileManager.default.fileExists(atPath: url.path) { return url }

        let image = Self.scanLikeImage(width: 900, height: 1270)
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

    /// 带真实中英文的位图：模拟扫描教材一页，OCR 能识别出文本，
    /// 这样测出来的 chunks 会真实非空，不会退化成空结果。
    private static func scanLikeImage(width: Int, height: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height,
                            bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.97, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 22, nil)
        let dark = CGColor(gray: 0.1, alpha: 1)
        let pageTitle = "第 \(Int.random(in: 1...9999)) 章 机器学习"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: dark]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: pageTitle, attributes: attrs))
        var baselineY = CGFloat(height - 140)
        ctx.textPosition = CGPoint(x: 80, y: baselineY)
        CTLineDraw(line, ctx)
        baselineY -= 40
        for i in 1...6 {
            let txt = "这是第 \(i) 行示例文本，包含一些 English words。"
            let l2 = CTLineCreateWithAttributedString(NSAttributedString(string: txt, attributes: attrs))
            ctx.textPosition = CGPoint(x: 80, y: baselineY)
            CTLineDraw(l2, ctx)
            baselineY -= 44
        }
        return ctx.makeImage()!
    }
}
