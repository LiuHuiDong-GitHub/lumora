import XCTest
import SwiftUI
import AppKit
@testable import LumoraUI
@testable import LumoraCore

/// 手稿区的画笔设备入口：悬停手稿时底部居中露出「连接画笔设备」，
/// 菜单里是系统连续互通（从 iPhone / iPad 添加）与本机兜底入口。
@MainActor
final class PencilDeviceTests: XCTestCase {

    private let state = ReaderState.shared
    private let bounds = CGSize(width: 900, height: 700)

    override func setUp() async throws {
        state.notes = []
        state.closeNotePanel()
        state.notePanelFrame = .default
        state.notePanelMode = .text
        state.isDirty = false
    }

    override func tearDown() async throws {
        state.notes = []
        state.closeNotePanel()
        state.notePanelFrame = .default
        state.notePanelMode = .text
        state.isDirty = false
    }

    private struct Bitmap {
        let p: [UInt8]; let w: Int; let h: Int
        func lum(_ x: Int, _ y: Int) -> Int {
            let i = (y * w + x) * 4
            return (Int(p[i]) + Int(p[i + 1]) + Int(p[i + 2])) / 3
        }
    }

    // MARK: 菜单（系统连续互通 + 本机兜底）

    func testDeviceMenuOffersContinuityDevicesAndFileFallback() {
        let menu = PencilDeviceMenu().buildMenu()
        XCTAssertEqual(menu.items.count, 2)
        XCTAssertEqual(menu.items[0].title, "从 iPhone 或 iPad 添加",
                       "第一项交给系统，由 macOS 填充附近的 iPad / iPhone")
        XCTAssertNotNil(menu.items[0].action,
                        "必须挂 readSelection(from:ofType:) 系统才会替换成设备列表")
        XCTAssertEqual(menu.items[1].title, "从文件导入速绘…", "没有可用设备时的本机入口")
    }

    // MARK: 按钮本体

    func testDeviceButtonRendersItsLabel() throws {
        final class Box { var called = false }
        let box = Box()
        let view = PencilDeviceButton { _ in box.called = true }
            .padding(10)
            .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertGreaterThan(cg.width, 120, "按钮应画出胶囊与文案")
        XCTAssertGreaterThan(cg.height, 20)
    }

    // MARK: 悬停手稿区才露出设备按钮

    func testHandwritingCanvasRevealsTheDeviceButtonOnlyWhenHovered() throws {
        let target = NotePanelTarget(annotationID: "hand-1", pageNumber: 2)
        state.openNotePanel(annotationID: target.annotationID, page: 2)
        state.notePanelMode = .handwriting    // 页签跨打开记忆，直接停在手稿

        // 未悬停 → 底部不应有按钮；悬停 → 底部居中露出「连接画笔设备」。
        func bottomCenterInk(hovering: Bool) throws -> Int {
            let panel = NotePanelView(bounds: bounds, genieTarget: nil, onClosed: {},
                                      pretendHoveringCanvas: hovering)
                .environment(state)
            let host = NSHostingView(rootView: panel)
            host.frame = CGRect(origin: .zero, size: bounds)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            pump(host, window, 0.12)
            let bm = try snapshot(host)
            window.orderOut(nil)

            let rect = NotePanelFrame.centered(in: bounds).rect
            let centerX = Int(rect.midX) * 2
            let bottom = Int(rect.maxY - 14) * 2      // 画布底内边
            var ink = 0
            for y in (bottom - 70)..<bottom {
                for x in (centerX - 150)..<(centerX + 150) where bm.lum(x, y) < 140 { ink += 1 }
            }
            return ink
        }

        let idle = try bottomCenterInk(hovering: false)
        let hovered = try bottomCenterInk(hovering: true)
        XCTAssertGreaterThan(hovered, 40,
                             "悬停手稿区后底部居中应露出设备按钮（文字像素 \(hovered)）")
        XCTAssertLessThan(idle, 10, "未悬停时不该有按钮（文字像素 \(idle)）")
    }

    func testHoverPickerSwitchesContentImmediatelyAtZeroDelay() {
        XCTAssertTrue(CapsuleHoverPicker<Int>.switchesImmediately(hoverDelay: 0))
        XCTAssertFalse(CapsuleHoverPicker<Int>.switchesImmediately(hoverDelay: 0.1))
    }

    private func pump(_ host: NSView, _ window: NSWindow, _ s: Double = 0.05) {
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(s))
    }

    private func snapshot(_ host: NSView) throws -> Bitmap {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let w = rep.pixelsWide, h = rep.pixelsHigh
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(try XCTUnwrap(rep.cgImage), in: CGRect(x: 0, y: 0, width: w, height: h))
        return Bitmap(p: pixels, w: w, h: h)
    }
}
