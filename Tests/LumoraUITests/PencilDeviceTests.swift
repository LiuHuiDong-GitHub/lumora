import XCTest
import SwiftUI
import AppKit
@testable import LumoraUI
@testable import LumoraCore

/// 画笔设备的「真实连接」通路：
/// - 系统连续互通项必须是 target = nil + `readSelectionFromPasteboard:ofType:`，
///   否则 macOS 不会把它换成附近 iPad / iPhone 的设备子菜单（之前连不上的原因）
/// - 主菜单常驻同一个系统项（系统只处理主菜单里的项）
/// - 通用剪贴板 / 文件导入 / Sidecar 实时手写三条兜底通路
/// - 手稿画布用 AppKit 事件层，鼠标与 Apple Pencil 都能实时画
@MainActor
final class PencilDeviceTests: XCTestCase {

    private let state = ReaderState.shared
    private let bounds = CGSize(width: 900, height: 700)

    override func setUp() async throws {
        state.loadSample()
        state.notes = []
        state.closeNotePanel()
        state.notePanelFrame = .default
        state.notePanelMode = .text
        state.pendingInkBackdrop = nil
        state.isDirty = false
    }

    override func tearDown() async throws {
        state.notes = []
        state.closeNotePanel()
        state.notePanelFrame = .default
        state.notePanelMode = .text
        state.pendingInkBackdrop = nil
        state.isDirty = false
    }

    private struct Bitmap {
        let p: [UInt8]; let w: Int; let h: Int
        func lum(_ x: Int, _ y: Int) -> Int {
            let i = (y * w + x) * 4
            return (Int(p[i]) + Int(p[i + 1]) + Int(p[i + 2])) / 3
        }
    }

    // MARK: 设备菜单（真实连接的关键）

    func testContinuityItemUsesResponderChainSoMacOSFillsInDevices() throws {
        let menu = PencilDeviceMenu.shared.makeMenu()
        let continuity = try XCTUnwrap(menu.items.first)
        XCTAssertEqual(continuity.title, "从 iPhone 或 iPad 添加")
        XCTAssertNil(continuity.target,
                     "target 必须是 nil（走响应链），否则系统不会注入附近设备子菜单")
        XCTAssertEqual(continuity.action, PencilDeviceMenu.continuityAction)
        XCTAssertEqual(NSStringFromSelector(PencilDeviceMenu.continuityAction),
                       "readSelectionFromPasteboard:ofType:",
                       "必须是系统识别的 services 动作名")
    }

    func testMenuOffersPasteFileAndSidecarFallbacks() {
        let titles = PencilDeviceMenu.shared.makeMenu().items.map(\.title)
        XCTAssertTrue(titles.contains("从剪贴板粘贴速绘"), "通用剪贴板通路")
        XCTAssertTrue(titles.contains("从文件导入速绘…"), "隔空投送 / 文件通路")
        XCTAssertTrue(titles.contains { $0.contains("Sidecar") }, "iPad + Apple Pencil 实时手写通路")
    }

    func testMainMenuItemIsInstalledOnceInTheEditMenu() {
        let mainMenu = NSMenu(title: "Main")
        let edit = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        edit.submenu = NSMenu(title: "编辑")
        mainMenu.addItem(edit)

        PencilDeviceMenu.installInMainMenu(mainMenu)
        PencilDeviceMenu.installInMainMenu(mainMenu)   // 再调用一次不应重复添加

        let editItems = edit.submenu?.items ?? []
        let continuity = editItems.filter { $0.action == PencilDeviceMenu.continuityAction }
        XCTAssertEqual(continuity.count, 1, "主菜单里应只有一项连续互通项")
        XCTAssertNil(continuity.first?.target, "主菜单项同样必须走响应链")
        XCTAssertTrue(PencilDeviceMenu.menuContainsContinuityItem(mainMenu))
    }

    /// SwiftUI 会频繁重建主菜单（.commands 里的状态一变就重建），一次性注入会被冲掉。
    /// 常驻器必须在菜单重建后把那一项补回来，否则设备列表永远不出现。
    func testContinuityItemSurvivesMainMenuRebuild() {
        func makeMainMenu() -> NSMenu {
            let menu = NSMenu(title: "Main")
            let edit = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
            edit.submenu = NSMenu(title: "编辑")
            menu.addItem(edit)
            return menu
        }

        let first = makeMainMenu()
        ContinuityMenuInstaller.shared.ensureContinuityItem(in: first)
        XCTAssertNotNil(ContinuityMenuInstaller.findContinuityItem(in: first))

        // 模拟 SwiftUI 重建：整棵菜单换新，注入项消失 → 必须能补回。
        let rebuilt = makeMainMenu()
        XCTAssertNil(ContinuityMenuInstaller.findContinuityItem(in: rebuilt), "前提：新菜单里还没有")
        ContinuityMenuInstaller.shared.ensureContinuityItem(in: rebuilt)

        let restored = ContinuityMenuInstaller.findContinuityItem(in: rebuilt)
        XCTAssertNotNil(restored, "菜单重建后必须自动补回连续互通项")
        XCTAssertEqual(restored?.action, PencilDeviceMenu.continuityAction)
        XCTAssertNil(restored?.target, "仍然必须是 target = nil（走响应链）")

        // 幂等：再来一次不会重复。
        ContinuityMenuInstaller.shared.ensureContinuityItem(in: rebuilt)
        let count = rebuilt.items.flatMap { [$0] + ($0.submenu?.items ?? []) }
            .filter { $0.action == PencilDeviceMenu.continuityAction }.count
        XCTAssertEqual(count, 1)
    }

    /// 系统没注入设备时，弹窗里要明说（用户就不会以为按钮坏了）。
    func testPopupMenuExplainsWhenNoDeviceSubmenuWasInjected() throws {
        let menu = PencilDeviceMenu.shared.makeMenu()
        let continuity = try XCTUnwrap(menu.items.first { $0.action == PencilDeviceMenu.continuityAction })
        XCTAssertNil(continuity.submenu)

        PencilDeviceMenu.shared.menuNeedsUpdate(menu)
        let hint = menu.items.first { $0.title.contains("系统还没给设备列表") }
        XCTAssertNotNil(hint, "系统没注入设备时应给出说明")
        XCTAssertEqual(hint?.isEnabled, false, "说明项不可点")

        // 系统注入后（有了设备子菜单），说明项要撤掉。
        continuity.submenu = NSMenu(title: "从 iPhone 或 iPad 添加")
        PencilDeviceMenu.shared.menuNeedsUpdate(menu)
        XCTAssertNil(menu.items.first { $0.title.contains("系统还没给设备列表") })
    }

    func testDedupeKeepsOnlyTheSystemInjectedItem() {
        let mainMenu = NSMenu(title: "Main")
        let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        edit.submenu = NSMenu(title: "Edit")
        mainMenu.addItem(edit)

        // 我们补的那一项；系统接管后会给它加上设备子菜单、并把标题换成占位串。
        let taken = PencilDeviceMenu.makeContinuityItem()
        taken.title = "<<Import From Device - unlocalized>>"
        taken.submenu = NSMenu(title: "设备")
        taken.submenu!.addItem(NSMenuItem(title: "Take Photo", action: nil, keyEquivalent: ""))
        edit.submenu!.addItem(taken)
        // 常驻器若没认出上面那一项，就会再补一个“死”副本 —— 正是要清掉的东西。
        let stray = PencilDeviceMenu.makeContinuityItem()
        edit.submenu!.addItem(stray)

        ContinuityMenuInstaller.shared.ensureContinuityItem(in: mainMenu)

        let family = edit.submenu!.items.filter { ContinuityMenuInstaller.isContinuityChild($0) }
        XCTAssertEqual(family.count, 1, "只应保留一项，避免出现点了没反应的死菜单项")
        XCTAssertNotNil(family.first?.submenu, "保留的应是系统接管、带设备列表的那一项")
        XCTAssertEqual(family.first?.title, "从 iPhone 或 iPad 添加", "占位标题要换成人话")
    }

    func testPopupMirrorsTheSystemDeviceList() {
        // 假设主菜单里已有系统给的设备列表：弹窗应把它复制过来。
        let systemMenu = NSMenu(title: "系统设备")
        systemMenu.addItem(NSMenuItem(title: "Take Photo", action: nil, keyEquivalent: ""))
        systemMenu.addItem(NSMenuItem(title: "Scan Documents", action: nil, keyEquivalent: ""))
        systemMenu.addItem(NSMenuItem(title: "Add Sketch", action: nil, keyEquivalent: ""))
        ContinuityMenuInstaller.shared.debugOverrideSystemSubmenu = systemMenu
        defer { ContinuityMenuInstaller.shared.debugOverrideSystemSubmenu = nil }

        let menu = PencilDeviceMenu.shared.makeMenu()
        PencilDeviceMenu.shared.menuNeedsUpdate(menu)

        let continuity = menu.items.first { PencilDeviceMenu.isContinuityMenuItem($0) }
        let kids = continuity?.submenu?.items.map(\.title) ?? []
        XCTAssertEqual(kids, ["Take Photo", "Scan Documents", "Add Sketch"],
                       "手稿里的弹窗应能看到和菜单栏一样的设备/功能列表")
        XCTAssertNil(menu.items.first { $0.title.contains("系统还没给设备列表") },
                     "有设备列表时不要再提示")
    }

    // MARK: 收到设备图像

    func testReceivingSketchOpensHandwritingTabAndStoresPendingImage() throws {
        let png = try XCTUnwrap(Self.tinyPNG())
        state.receiveContinuitySketch(png)

        XCTAssertEqual(state.pendingInkBackdrop, png)
        XCTAssertEqual(state.notePanelMode, .handwriting, "收到速绘应直接切到手稿页")
        XCTAssertNotNil(state.notePanel, "面板没开时应自动打开")
        XCTAssertNotNil(state.lastInkDeliveryAt)

        // 画布取走一次后清空，避免重复铺图。
        XCTAssertEqual(state.consumePendingInkBackdrop(), png)
        XCTAssertNil(state.pendingInkBackdrop)
    }

    func testPasteboardImageIsNormalisedToPNG() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.lockFocus()
        NSColor.systemYellow.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        image.unlockFocus()
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        pasteboard.setData(tiff, forType: .tiff)

        let data = try XCTUnwrap(PencilDeviceMenu.imageData(from: pasteboard))
        XCTAssertNotNil(NSImage(data: data), "取到的数据应能当图像用")
        let rep = NSBitmapImageRep(data: data)
        XCTAssertEqual(rep?.representation(using: .png, properties: [:])?.count, data.count,
                       "应统一归一化成 PNG")
    }

    // MARK: 手稿画布：真实事件层

    func testMouseDragOnCanvasCommitsANormalisedStroke() throws {
        final class Box { var strokes: [[CGPoint]] = []; var pressure: CGFloat = 0 }
        let box = Box()
        let canvas = InkCanvas(backdrop: nil, strokes: [], lineWidth: 2,
                               onCommit: { stroke, pressure in
                                   box.strokes.append(contentsOf: stroke)
                                   box.pressure = pressure
                               },
                               onImagePasted: { _ in })
        let host = NSHostingView(rootView: canvas.frame(width: 400, height: 300))
        host.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        pump(host, window)

        func post(_ type: NSEvent.EventType, _ p: CGPoint) {
            guard let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil,
                                             eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            window.sendEvent(e)
            pump(host, window, 0.02)
        }
        func windowPoint(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: 300 - p.y) }

        post(.leftMouseDown, windowPoint(CGPoint(x: 40, y: 60)))
        for i in 1...4 {
            post(.leftMouseDragged, windowPoint(CGPoint(x: 40 + CGFloat(i) * 20, y: 60 + CGFloat(i) * 10)))
        }
        post(.leftMouseUp, windowPoint(CGPoint(x: 140, y: 110)))
        pump(host, window)
        window.orderOut(nil)

        let stroke = try XCTUnwrap(box.strokes.first, "鼠标拖拽应提交一笔")
        XCTAssertGreaterThan(stroke.count, 2)
        XCTAssertEqual(stroke.first?.x ?? -1, 0.1, accuracy: 0.05, "归一化到画布宽")
        XCTAssertEqual(stroke.first?.y ?? -1, 0.2, accuracy: 0.05, "归一化到画布高")
        XCTAssertEqual(box.pressure, 0.5, accuracy: 0.001, "鼠标没有压感，用中间值")
    }

    func testCommittedStrokesAreActuallyPainted() throws {
        let view = InkCanvasNSView(frame: CGRect(x: 0, y: 0, width: 200, height: 120))
        view.apply(backdrop: nil,
                   strokes: [[CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.9, y: 0.8)]],
                   lineWidth: 3)
        view.layoutSubtreeIfNeeded()

        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let w = rep.pixelsWide, h = rep.pixelsHigh
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(try XCTUnwrap(rep.cgImage), in: CGRect(x: 0, y: 0, width: w, height: h))

        var ink = 0
        for y in stride(from: 0, to: h, by: 2) {
            for x in stride(from: 0, to: w, by: 2) where pixels[(y * w + x) * 4] < 120 { ink += 1 }
        }
        XCTAssertGreaterThan(ink, 20, "已保存的笔迹必须真的画在画布上（命中像素 \(ink)）")
    }

    func testPenPressureChangesStrokeWidth() {
        let thin = InkCanvasNSView.width(base: 2, pressure: 0)
        let mid = InkCanvasNSView.width(base: 2, pressure: 0.5)
        let thick = InkCanvasNSView.width(base: 2, pressure: 1)
        XCTAssertLessThan(thin, mid, "轻按更细")
        XCTAssertLessThan(mid, thick, "用力更粗")
        XCTAssertGreaterThanOrEqual(thin, 1, "不会细到看不见")
    }

    // MARK: 悬停才露出设备按钮

    func testHandwritingCanvasRevealsTheDeviceButtonOnlyWhenHovered() throws {
        let target = NotePanelTarget(annotationID: "hand-1", pageNumber: 2)
        state.openNotePanel(annotationID: target.annotationID, page: 2)
        state.notePanelMode = .handwriting

        func render(hovering: Bool) throws -> Bitmap {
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
            return bm
        }

        let idle = try render(hovering: false)
        let hovered = try render(hovering: true)

        // 逐像素比对两次渲染：只有「按钮出现」这一处会变。
        let rect = NotePanelFrame.centered(in: bounds).rect
        let bandTop = Int(rect.maxY - 84) * 2
        let bandBottom = Int(rect.maxY - 8) * 2
        let bandLeft = Int(rect.midX - 150) * 2
        let bandRight = Int(rect.midX + 150) * 2

        func changedPixels(_ box: (Int, Int, Int, Int)) -> Int {
            var count = 0
            for y in box.1..<box.3 {
                for x in box.0..<box.2
                where abs(idle.lum(x, y) - hovered.lum(x, y)) > 12 { count += 1 }
            }
            return count
        }

        let inBand = changedPixels((bandLeft, bandTop, bandRight, bandBottom))
        // 对照：手稿区顶部同样大小的一块，应该几乎没变化。
        let controlTop = Int(rect.minY + 90) * 2
        let controlBottom = Int(rect.minY + 166) * 2
        let control = changedPixels((bandLeft, controlTop, bandRight, controlBottom))

        XCTAssertGreaterThan(inBand, 400,
                             "悬停手稿区后，底部居中应出现设备按钮（变化像素 \(inBand)）")
        XCTAssertGreaterThan(inBand, control * 4 + 100,
                             "变化应集中在底部居中（底部 \(inBand) vs 对照 \(control)）")
    }

    func testHoverPickerSwitchesContentImmediatelyAtZeroDelay() {
        XCTAssertTrue(CapsuleHoverPicker<Int>.switchesImmediately(hoverDelay: 0))
        XCTAssertFalse(CapsuleHoverPicker<Int>.switchesImmediately(hoverDelay: 0.1))
    }

    // MARK: 工具

    static func tinyPNG() -> Data? {
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.black.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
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
