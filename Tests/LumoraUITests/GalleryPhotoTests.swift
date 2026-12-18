import XCTest
import SwiftUI
import AppKit
import ImageIO
@testable import LumoraUI
@testable import LumoraCore

/// 稿图照片：排序、导入降采样、解码缓存、以及「没照片时中央是添加框」的版式验收。
@MainActor
final class GalleryPhotoTests: XCTestCase {

    // MARK: 拖拽排序

    func testDraggingFirstPhotoOntoLastMovesItToTheEnd() {
        var photos = [GalleryPhoto(id: "a", data: Data([1])),
                      GalleryPhoto(id: "b", data: Data([2])),
                      GalleryPhoto(id: "c", data: Data([3]))]
        XCTAssertTrue(PhotoReorder.move(&photos, dragging: "a", onto: "c"))
        XCTAssertEqual(photos.map(\.id), ["b", "c", "a"])
    }

    func testDraggingLastPhotoOntoFirstMovesItToTheFront() {
        var photos = [GalleryPhoto(id: "a", data: Data([1])),
                      GalleryPhoto(id: "b", data: Data([2])),
                      GalleryPhoto(id: "c", data: Data([3]))]
        XCTAssertTrue(PhotoReorder.move(&photos, dragging: "c", onto: "a"))
        XCTAssertEqual(photos.map(\.id), ["c", "a", "b"])
    }

    func testDraggingMiddlePhotoOntoTargetKeepsOrderSane() {
        var photos = [GalleryPhoto(id: "a", data: Data([1])),
                      GalleryPhoto(id: "b", data: Data([2])),
                      GalleryPhoto(id: "c", data: Data([3])),
                      GalleryPhoto(id: "d", data: Data([4]))]
        XCTAssertTrue(PhotoReorder.move(&photos, dragging: "b", onto: "d"))
        XCTAssertEqual(photos.map(\.id), ["a", "c", "d", "b"])
    }

    func testDroppingAPhotoOnItselfChangesNothing() {
        var photos = [GalleryPhoto(id: "a", data: Data([1])),
                      GalleryPhoto(id: "b", data: Data([2]))]
        XCTAssertFalse(PhotoReorder.move(&photos, dragging: "a", onto: "a"))
        XCTAssertEqual(photos.map(\.id), ["a", "b"])
    }

    // MARK: 导入降采样

    func testPhotoImportDownsamplesHugePhotos() throws {
        let big = try makePNG(width: 4000, height: 3000)
        let normalized = PhotoImport.normalize(big, maxPixel: 2048)

        let source = try XCTUnwrap(CGImageSourceCreateWithData(normalized as CFData, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try XCTUnwrap(props[kCGImagePropertyPixelWidth] as? Int)
        let height = try XCTUnwrap(props[kCGImagePropertyPixelHeight] as? Int)

        XCTAssertLessThanOrEqual(max(width, height), 2048, "导入应把最长边压到 2048 以内")
        XCTAssertLessThan(normalized.count, big.count, "压完体积应明显变小（原来 \(big.count) 现在 \(normalized.count)）")
        XCTAssertEqual(Double(width) / Double(height), 4.0 / 3.0, accuracy: 0.02, "比例不能变")
    }

    func testPhotoImportKeepsUnreadableDataIntact() {
        let junk = Data([0x01, 0x02, 0x03])
        XCTAssertEqual(PhotoImport.normalize(junk), junk, "解析不了就原样保留，绝不丢照片")
    }

    // MARK: 解码缓存

    func testSecondDecodeComesFromCache() throws {
        let png = try makePNG(width: 400, height: 300)
        let first = try XCTUnwrap(ImageDecodeCache.shared.image(id: "cache-1", data: png, maxPixel: 160))
        let second = try XCTUnwrap(ImageDecodeCache.shared.image(id: "cache-1", data: png, maxPixel: 160))
        XCTAssertTrue((first as AnyObject) === (second as AnyObject), "同一张同一尺寸应直接命中缓存")
        XCTAssertLessThanOrEqual(max(first.size.width, first.size.height), 160, "缩略图应被降采样")
    }

    func testForgetEvictsTheCachedImage() throws {
        let png = try makePNG(width: 200, height: 200)
        let first = try XCTUnwrap(ImageDecodeCache.shared.image(id: "cache-2", data: png, maxPixel: 160))
        ImageDecodeCache.shared.forget(id: "cache-2")
        let second = try XCTUnwrap(ImageDecodeCache.shared.image(id: "cache-2", data: png, maxPixel: 160))
        XCTAssertFalse((first as AnyObject) === (second as AnyObject), "删掉后应重新解码")
    }

    // MARK: 版式：没照片时添加框在显示区中央

    func testEmptyGalleryPutsTheAddBoxInTheMiddleOfTheStage() throws {
        let state = ReaderState.shared
        let bounds = CGSize(width: 900, height: 760)
        state.notes = []
        state.notePanelFrame = .centered(in: bounds)
        state.openNotePanel(annotationID: "gallery-empty", page: 2)
        state.notePanelMode = .images

        // ① 空图库：显示区中央应是虚线添加框（浅灰但有内容）。
        let withEmpty = try render(bounds: bounds)
        XCTAssertGreaterThan(withEmpty.centerInk, 200,
                             "显示区中央应有虚线添加框（测得中央深色像素 \(withEmpty.centerInk)）")

        // ② 放一张全黑照片：画面上应出现大片纯黑像素（照片本身）。
        let emptyBlack = darkPixels(withEmpty.image, below: 100)
        let png = try makePNG(width: 600, height: 800, color: .black)
        state.upsertNotePanel(target: NotePanelTarget(annotationID: "gallery-empty", pageNumber: 2),
                              content: nil, source: .keyboard,
                              imageBase64s: [png.base64EncodedString()], strokes: [])

        let withPhoto = try render(bounds: bounds)
        let photoBlack = darkPixels(withPhoto.image, below: 100)
        XCTAssertGreaterThan(photoBlack, emptyBlack + 10_000,
                             "有照片后应出现大片照片像素（空态 \(emptyBlack) → 有照片 \(photoBlack)）")

        state.closeNotePanel()
        state.notes = []
    }

    // MARK: 去重

    /// 同一张照片加第二次不该出现第二个缩略图：id 就是内容签名。
    func testIdenticalPhotosCollapseToSingleEntry() throws {
        let png = try makePNG(width: 80, height: 120, color: .black)
        let first = GalleryPhoto(data: png)
        let second = GalleryPhoto(data: png)
        XCTAssertEqual(first.id, second.id, "同一张照片应得到同一个内容签名")

        var seen = Set<String>()
        var kept: [GalleryPhoto] = []
        for data in [png, png, png] {
            let photo = GalleryPhoto(data: data)
            if seen.insert(photo.id).inserted { kept.append(photo) }
        }
        XCTAssertEqual(kept.count, 1, "重复照片应只保留一张")
    }

    /// 不同内容必须是不同的 id（否则去重会误杀）。
    func testDifferentPhotosKeepDistinctIDs() throws {
        let a = GalleryPhoto(data: try makePNG(width: 80, height: 120, color: .black))
        let b = GalleryPhoto(data: try makePNG(width: 80, height: 120, color: .white))
        XCTAssertNotEqual(a.id, b.id)
    }

    /// 签名稳定：同一份数据算两次必须一致（缩略图/磁盘缓存都靠它命中）。
    func testSignatureIsStable() throws {
        let png = try makePNG(width: 30, height: 30, color: .black)
        XCTAssertEqual(GalleryPhoto.signature(of: png), GalleryPhoto.signature(of: png))
    }

    // MARK: 工具

    override func setUp() async throws {
        ReaderState.shared.closeNotePanel()
        ReaderState.shared.notes = []
    }

    override func tearDown() async throws {
        let state = ReaderState.shared
        state.closeNotePanel()
        state.notes = []
        // 页签是全局共享状态：用完必须还原，否则会污染后续版式用例。
        state.notePanelMode = .text
    }

    /// 低于阈值的像素个数（用来判断「照片这一大块黑」是否画出来了）。
    private func darkPixels(_ image: Rendered, below threshold: Int) -> Int {
        var count = 0
        for y in stride(from: 0, to: image.h, by: 2) {
            for x in stride(from: 0, to: image.w, by: 2) where image.lum(x, y) < threshold {
                count += 1
            }
        }
        return count
    }

    private struct Rendered {
        let pixels: [UInt8]; let w: Int; let h: Int
        func lum(_ x: Int, _ y: Int) -> Int {
            let i = (y * w + x) * 4
            return (Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2])) / 3
        }
    }

    /// 显示区（面板右侧）中央一小块里的「明显深于背景」的像素数。
    private var lastRendered: Rendered?

    private func render(bounds: CGSize) throws -> (centerInk: Int, image: Rendered) {
        let host = NSHostingView(rootView: NotePanelView(bounds: bounds, genieTarget: nil, onClosed: {})
            .environment(ReaderState.shared))
        host.frame = CGRect(origin: .zero, size: bounds)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let w = rep.pixelsWide, h = rep.pixelsHigh
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(try XCTUnwrap(rep.cgImage), in: CGRect(x: 0, y: 0, width: w, height: h))
        window.orderOut(nil)

        let image = Rendered(pixels: pixels, w: w, h: h)
        lastRendered = image

        // 显示区中心：面板右半边的中间
        let panel = NotePanelFrame.centered(in: bounds).rect
        let cx = Int(panel.midX + panel.width * 0.22) * 2
        let cy = Int(panel.midY) * 2
        var ink = 0
        for y in (cy - 60)..<(cy + 60) {
            for x in (cx - 60)..<(cx + 60) where image.lum(x, y) < 230 { ink += 1 }
        }
        return (ink, image)
    }

    private func makePNG(width: Int, height: Int, color: NSColor = .systemBlue) throws -> Data {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }
}
