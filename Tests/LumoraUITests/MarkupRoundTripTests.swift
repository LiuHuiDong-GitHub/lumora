import XCTest
import AppKit
import SwiftUI
@testable import LumoraUI
@testable import LumoraCore

/// 「把手稿交给系统『标记』、写完保存自动收回来」这条往返链路的验收。
@MainActor
final class MarkupRoundTripTests: XCTestCase {

    // MARK: 画布快照

    func testSnapshotIsPaperColouredWithInkOnTop() throws {
        let strokes = [[CGPoint(x: 0.1, y: 0.5), CGPoint(x: 0.9, y: 0.5)]]
        let data = try XCTUnwrap(CanvasSnapshot.png(paper: .paper, backdrop: nil,
                                                     strokes: strokes,
                                                     size: CGSize(width: 300, height: 200)))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        let w = rep.pixelsWide, h = rep.pixelsHigh
        XCTAssertGreaterThan(w, 300, "送出去的图应比点尺寸大，iPad 上才看得清")

        func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return (0, 0, 0) }
            return (c.redComponent * 255, c.greenComponent * 255, c.blueComponent * 255)
        }

        // 角落是米色纸（#FAF6EB）：R 最高、B 最低。
        let corner = rgb(4, 4)
        XCTAssertGreaterThan(corner.0, 240, "纸张应是米色偏亮（实测 R=\(Int(corner.0))）")
        XCTAssertLessThan(corner.2, 245, "米色纸的蓝通道应偏低（实测 B=\(Int(corner.2))）")

        // 中间横线上有墨色笔迹：明显比纸深。
        let mid = rgb(w / 2, h / 2)
        XCTAssertLessThan(mid.0, 150, "横线中点应有笔迹（实测 R=\(Int(mid.0))）")
    }

    func testSnapshotKeepsBackdropUnderTheInk() throws {
        // 一张纯红底图 + 一条竖向笔迹：底图要在，笔迹也在。
        let backdrop = try XCTUnwrap(redPNG())
        let strokes = [[CGPoint(x: 0.5, y: 0.05), CGPoint(x: 0.5, y: 0.95)]]
        let data = try XCTUnwrap(CanvasSnapshot.png(paper: .white, backdrop: backdrop,
                                                     strokes: strokes,
                                                     size: CGSize(width: 200, height: 200),
                                                     scale: 2))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        let w = rep.pixelsWide, h = rep.pixelsHigh
        func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return (0, 0, 0) }
            return (c.redComponent * 255, c.greenComponent * 255, c.blueComponent * 255)
        }
        let backdropSpot = rgb(Int(Double(w) * 0.15), h / 2)
        XCTAssertGreaterThan(backdropSpot.0, 180, "底图应保留在画布里")
        XCTAssertLessThan(backdropSpot.1, 90, "底图应是红色")
        let inkSpot = rgb(w / 2, h / 2)
        XCTAssertLessThan(inkSpot.0, 150, "笔迹应压在底图之上")
    }

    // MARK: 往返：写完保存 → 自动收回

    func testImportHappensAfterTheFileIsRewritten() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let original = try XCTUnwrap(CanvasSnapshot.png(paper: .paper, backdrop: nil, strokes: [],
                                                         size: CGSize(width: 200, height: 150)))
        // 「用户画完」：把文件换成一张带笔迹的新图（原子写，inode 会变）
        let annotated = try XCTUnwrap(CanvasSnapshot.png(
            paper: .paper, backdrop: nil,
            strokes: [[CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.8, y: 0.4)]],
            size: CGSize(width: 200, height: 150)))

        var imported: Data?
        let trip = MarkupRoundTrip(opener: { url in
            // 模拟系统「标记」被打开后，用户隔一会儿写完并保存
            Task {
                try? await Task.sleep(nanoseconds: 700_000_000)
                try? annotated.write(to: url, options: .atomic)
            }
            return .success(())
        }, directory: dir,
           pollInterval: .milliseconds(80),
           settleDelay: .milliseconds(250),
           timeout: .seconds(20))

        trip.start(png: original) { imported = $0 }
        try await waitUntil(timeout: 20) { trip.phase == .imported }

        XCTAssertEqual(imported, annotated, "收回来的应该正是「标记」保存的那张图")
        XCTAssertFalse(trip.isBusy)
        // 临时文件用完即删，不占用户缓存。
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertTrue(leftovers.isEmpty, "收图后临时图片应被清理（残留：\(leftovers)）")
    }

    func testNoImportWhenNothingIsWritten() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let original = try XCTUnwrap(CanvasSnapshot.png(paper: .paper, backdrop: nil, strokes: [],
                                                         size: CGSize(width: 120, height: 90)))
        var imported = false
        let trip = MarkupRoundTrip(opener: { _ in .success(()) },
                                   directory: dir,
                                   pollInterval: .milliseconds(60),
                                   settleDelay: .milliseconds(150),
                                   timeout: .milliseconds(1200))

        trip.start(png: original) { _ in imported = true }
        try await waitUntil(timeout: 20) {
            if case .failed = trip.phase { return true }
            return false
        }
        XCTAssertFalse(imported, "没人写文件时绝不能把原文当结果收回来")
        if case .failed(let message) = trip.phase {
            XCTAssertTrue(message.contains("超时"), "应提示等待超时（实际：\(message)）")
        } else {
            XCTFail("应当在超时后进入失败态")
        }
    }

    func testOpeningFailureSurfacesToTheUI() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let original = try XCTUnwrap(CanvasSnapshot.png(paper: .paper, backdrop: nil, strokes: [],
                                                         size: CGSize(width: 120, height: 90)))
        let trip = MarkupRoundTrip(opener: { _ in .failure(.noAccessibilityPermission) },
                                   directory: dir,
                                   pollInterval: .milliseconds(60),
                                   settleDelay: .milliseconds(150),
                                   timeout: .seconds(5))

        trip.start(png: original) { _ in
            XCTFail("打开失败时不该回传图片")
        }
        try await waitUntil(timeout: 10) {
            if case .failed = trip.phase { return true }
            return false
        }
        guard case .failed(let message) = trip.phase else {
            return XCTFail("应进入失败态")
        }
        XCTAssertTrue(message.contains("辅助功能"), "应提示缺少辅助功能权限（实际：\(message)）")
    }

    // MARK: 文件签名（为什么不能只看 mtime）

    func testSignatureSeesAtomicReplaceViaInode() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("a.png")
        try Data([0x01, 0x02, 0x03]).write(to: url)

        let before = try XCTUnwrap(MarkupRoundTrip.signature(of: url))
        // 原子替换：新文件 + rename（inode 一定变）
        let replacement = dir.appendingPathComponent("b.png")
        try Data([0x04, 0x05, 0x06, 0x07]).write(to: replacement)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: replacement)
        let after = try XCTUnwrap(MarkupRoundTrip.signature(of: url))

        XCTAssertNotEqual(before, after)
        XCTAssertNotEqual(before.inode, after.inode, "原子保存会换 inode，只比 mtime 会漏")
    }

    func testSignatureOfMissingFileIsNil() {
        XCTAssertNil(MarkupRoundTrip.signature(of: URL(fileURLWithPath: "/tmp/不存在的-\(UUID()).png")))
    }

    // MARK: 工具

    private func waitUntil(timeout: TimeInterval,
                           _ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(nanoseconds: 60_000_000)
        }
        XCTFail("等待条件超时（\(timeout) 秒）")
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LumoraMarkup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func redPNG() -> Data? {
        let size = CGSize(width: 100, height: 100)
        guard let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 0.85, green: 0.15, blue: 0.2, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        guard let cg = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
}
