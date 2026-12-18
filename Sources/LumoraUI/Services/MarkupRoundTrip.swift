import Foundation
import AppKit
import ApplicationServices
import LumoraCore

#if canImport(AppKit)

// MARK: - 画布快照（把手稿渲成 PNG 送去「标记」）

/// 把手稿画布渲成一张 PNG：**纸张底色 + 底图 + 已有笔迹**，
/// 在 iPad / iPhone 上打开的就是用户眼前这张手稿，可以接着写。
///
/// 坐标约定与 `InkCanvas` 一致：笔迹是画布内的归一化坐标，原点左上。
public enum CanvasSnapshot {

    /// 送去「标记」的图片边长（像素）。iPhone / iPad 上看得清，又不至于太大。
    public static let defaultScale: CGFloat = 2
    public static let minPixelEdge: CGFloat = 600
    public static let maxPixelEdge: CGFloat = 2400

    public static func png(paper: CanvasPaper,
                           backdrop: Data?,
                           strokes: [[CGPoint]],
                           size: CGSize,
                           lineWidth: CGFloat = 2,
                           scale: CGFloat = defaultScale) -> Data? {
        let pointSize = CGSize(width: max(size.width, 1), height: max(size.height, 1))
        var px = CGSize(width: pointSize.width * scale, height: pointSize.height * scale)
        // 限制像素范围：太小 iPad 上看不清，太大「标记」打开慢。
        let longest = max(px.width, px.height)
        if longest > maxPixelEdge {
            let k = maxPixelEdge / longest
            px = CGSize(width: px.width * k, height: px.height * k)
        } else if longest < minPixelEdge {
            let k = minPixelEdge / longest
            px = CGSize(width: px.width * k, height: px.height * k)
        }
        let width = Int(px.width.rounded()), height = Int(px.height.rounded())
        guard width > 0, height > 0 else { return nil }

        guard let ctx = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        let canvas = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))

        // 1) 纸张底色
        ctx.setFillColor(paper.fillColor.cgColor)
        ctx.fill(canvas)

        // 2) 底图（等比居中，与画布上的画法一致）
        if let data = backdrop, let image = NSImage(data: data),
           let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
           cg.width > 0, cg.height > 0 {
            let k = min(canvas.width / CGFloat(cg.width), canvas.height / CGFloat(cg.height))
            let w = CGFloat(cg.width) * k, h = CGFloat(cg.height) * k
            let rect = CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h)
            ctx.draw(cg, in: rect)
        }

        // 3) 笔迹（归一化 → 像素；CoreGraphics 原点在左下，所以 y 要翻转）
        ctx.setStrokeColor(paper.inkColor.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let grow = canvas.width / pointSize.width
        ctx.setLineWidth(max(1, lineWidth * grow))
        for stroke in strokes where stroke.count > 1 {
            let path = CGMutablePath()
            path.move(to: pixelPoint(stroke[0], in: canvas))
            for p in stroke.dropFirst() { path.addLine(to: pixelPoint(p, in: canvas)) }
            ctx.addPath(path)
            ctx.strokePath()
        }

        guard let cgImage = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    static func pixelPoint(_ normalized: CGPoint, in canvas: CGRect) -> CGPoint {
        CGPoint(x: normalized.x * canvas.width,
                y: canvas.height - normalized.y * canvas.height)
    }
}

// MARK: - 用系统「标记」打开图片（Finder 右键 → Quick Actions → Markup）

/// 第三方 App 没有公开 API 能直接调起「标记」，但 Finder 的
/// 「快速操作 ▸ 标记」（Quick Actions ▸ Markup）可以，而且它保存的是**原文件**。
/// 这里就复刻人手操作：在 Finder 里选中文件 → 右键 → 按 Q A Enter M Enter。
///
/// 需要「辅助功能」权限：读 Finder 的元素位置、以及发合成鼠标/键盘事件都靠它。
public enum FinderMarkup {

    public enum Failure: LocalizedError {
        case noAccessibilityPermission
        case finderNotRunning
        case selectionNotFound

        public var errorDescription: String? {
            switch self {
            case .noAccessibilityPermission:
                return "需要「辅助功能」权限才能调起系统「标记」：系统设置 ▸ 隐私与安全性 ▸ 辅助功能 里勾选 Lumora，然后重启 App"
            case .finderNotRunning:
                return "没有找到访达（Finder）"
            case .selectionNotFound:
                return "在访达里没定位到刚选中的文件"
            }
        }
    }

    /// 菜单项首字母序列：Quick Actions → Markup。
    /// Q、A 是「Quick Actions」的输入，M 是「Markup」的输入。
    public static let keySequence: [CGKeyCode] = [12, 0, 36, 46, 36]   // q a return m return

    /// 是否已经拿到「辅助功能」权限。
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// 申请权限（会弹系统授权面板，只会弹一次）。
    @discardableResult
    public static func requestTrust() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// 用 Finder 的「快速操作 ▸ 标记」打开这个文件。
    ///
    /// 全程只有三步等待，且都是「等到就立刻往下走」而不是硬等：
    /// 1. 等访达把文件选中（最多 700ms）；
    /// 2. 右键后等上下文菜单真的出现（最多 500ms）——菜单一出现就立刻发按键，
    ///    用户几乎看不到菜单停留；
    /// 3. 按键之间的间隔压到 110ms，整串 Q A Enter M Enter 约 0.5 秒走完。
    /// 加起来从约 3.5 秒降到 0.8 秒左右，过程基本一闪而过。
    @MainActor
    public static func open(_ url: URL) async -> Result<Void, Failure> {
        guard isTrusted else {
            requestTrust()
            return .failure(.noAccessibilityPermission)
        }
        guard let finder = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            return .failure(.finderNotRunning)
        }

        // 1) 在访达里定位并选中，然后**轮询**等它真的选中（比固定等 900ms 快一倍）
        NSWorkspace.shared.activateFileViewerSelecting([url])
        finder.activate(options: [.activateAllWindows])
        let pid = finder.processIdentifier

        // 把访达窗口缩到屏幕右下角的一小块：右键菜单、按键都发生在这个小窗口里，
        // 用户几乎不会注意到（整段过程不到 1 秒）。
        var row: CGRect? = await poll(timeoutMS: 450, intervalMS: 40) { () -> CGRect? in
            shrinkFinderWindow(app: pid)
            return selectedRowRect(app: pid)
        }
        if row == nil {
            row = await poll(timeoutMS: 500, intervalMS: 60) {
                selectedRowRect(app: pid)
            }
        }
        guard let row else { return .failure(.selectionNotFound) }
        // 2) 右键，然后等菜单出现（出现就立刻继续，不浪费一帧）
        let point = CGPoint(x: row.minX + 80, y: row.midY)
        postClick(point, right: true)
        _ = await poll(timeoutMS: 500, intervalMS: 25) {
            contextMenuIsVisible() ? true : nil
        }

        // 3) 按键：Q A 几乎连发，Enter/M/Enter 之间只留足够让菜单跟上的间隔
        for (index, code) in keySequence.enumerated() {
            postKey(code)
            if index < keySequence.count - 1 {
                try? await Task.sleep(nanoseconds: 110_000_000)
            }
        }
        // 4) 一步到位：替用户点掉「Annotate on iOS Device」，打开 iPad / iPhone 连接。
        // 超时后静默跳过，用户可以手动点（按钮不存在时也不会报错）。
        _ = await pressAnnotateOniOSDevice(app: pid)
        return .success(())
    }

    /// 反复跑 `probe` 直到拿到非 nil 结果或超时。
    private static func poll<T>(timeoutMS: Int, intervalMS: Int,
                                _ probe: () -> T?) async -> T? {
        let steps = max(1, timeoutMS / max(intervalMS, 1))
        for _ in 0..<steps {
            if let value = probe() { return value }
            try? await Task.sleep(nanoseconds: UInt64(intervalMS) * 1_000_000)
        }
        return probe()
    }

    /// 把访达最前面的窗口缩到屏幕右下角，减少这一套操作被用户「看见」的面积。
    /// 失败就什么也不做（不影响主流程）。
    static func shrinkFinderWindow(app pid: pid_t) {
        let axApp = AXUIElementCreateApplication(pid)
        guard let windows = copyValue(axApp, kAXWindowsAttribute) as? [AXUIElement],
              let window = windows.first else { return }
        // 只在还没缩过的时候动，避免每 40ms 重复设置把窗口抖起来。
        if let size = copySize(window, kAXSizeAttribute), size.width <= 460, size.height <= 300 {
            return
        }
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        var targetSize = CGSize(width: 440, height: 280)
        if let sizeValue = AXValueCreate(.cgSize, &targetSize) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
        var origin = CGPoint(x: screen.maxX - 440 - 12, y: screen.minY + 12)
        if let originValue = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, originValue)
        }
    }

    /// 上下文菜单在 WindowServer 里是 Finder 名下的浮层窗口（layer > 0）。
    /// 用这个信号判断「菜单真的弹出来了」，比 sleep 更准也更快。
    static func contextMenuIsVisible() -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for window in list {
            guard let owner = window[kCGWindowOwnerName as String] as? String, owner == "Finder",
                  let layer = window[kCGWindowLayer as String] as? Int, layer > 0 else { continue }
            return true
        }
        return false
    }

    /// 「标记」窗口里的「Annotate on iOS Device」按钮可辅助功能触达，
    /// 所以替用户把它按掉：打开 Markup → 点这个按钮 → iPad/iPhone 弹出来。
    /// 如果附近没配对设备，系统会自己提示“无可用设备”，不影响主流程；
    /// 超时后也静默跳过，让用户手动点。
    static func pressAnnotateOniOSDevice(app pid: pid_t, timeoutMS: Int = 2200) async -> Bool {
        let start = DispatchTime.now()
        let axApp = AXUIElementCreateApplication(pid)
        let limit = UInt64(timeoutMS) * 1_000_000
        while true {
            guard let windows = copyValue(axApp, kAXWindowsAttribute) as? [AXUIElement] else { break }
            for window in windows
                    where text(window, kAXSubroleAttribute) == "AXQuickLookSubrole"
                    || text(window, kAXTitleAttribute) == "Quick Look" {
                if let button = findAnnotateOniOSButton(window) {
                    AXUIElementPerformAction(button, kAXPressAction as CFString)
                    return true
                }
            }
            if DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds >= limit { break }
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
        return false
    }

    /// 深度优先找「标记」工具栏里的「Annotate on iOS Device」按钮。
    private static func findAnnotateOniOSButton(_ element: AXUIElement) -> AXUIElement? {
        let haystack = (text(element, kAXTitleAttribute) + " "
                        + text(element, kAXDescriptionAttribute) + " "
                        + text(element, kAXHelpAttribute)).lowercased()
        if haystack.contains("annotate") && haystack.contains("ios") {
            return element
        }
        let role = text(element, kAXRoleAttribute)
        if role != kAXStaticTextRole as String {
            for kid in (copyValue(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                if let found = findAnnotateOniOSButton(kid) { return found }
            }
        }
        return nil
    }

    // MARK: 找选中行

    static func selectedRowRect(app pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        var budget = 4000
        let windows = copyChildren(app)
        for window in windows ?? [] {
            if let row = findSelectedRow(window, depth: 0, budget: &budget),
               let rect = rect(of: row) {
                return rect
            }
        }
        return nil
    }

    private static func findSelectedRow(_ element: AXUIElement, depth: Int,
                                        budget: inout Int) -> AXUIElement? {
        guard depth < 14, budget > 0 else { return nil }
        budget -= 1
        if copyString(element, kAXRoleAttribute) == (kAXRowRole as String),
           copyBool(element, kAXSelectedAttribute) == true {
            return element
        }
        for child in copyChildren(element) ?? [] {
            if let found = findSelectedRow(child, depth: depth + 1, budget: &budget) {
                return found
            }
        }
        return nil
    }

    private static func rect(of element: AXUIElement) -> CGRect? {
        guard let origin = copyPoint(element, kAXPositionAttribute),
              let size = copySize(element, kAXSizeAttribute),
              size.width > 20, size.height > 4 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    // MARK: AX 取值

    private static func copyValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func copyString(_ element: AXUIElement, _ attribute: String) -> String? {
        copyValue(element, attribute) as? String
    }

    /// 取属性并当成字符串（缺失时为空串）。
    private static func text(_ element: AXUIElement, _ attribute: String) -> String {
        copyString(element, attribute) ?? ""
    }

    private static func copyBool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        copyValue(element, attribute) as? Bool
    }

    private static func copyChildren(_ element: AXUIElement) -> [AXUIElement]? {
        copyValue(element, kAXChildrenAttribute) as? [AXUIElement]
    }

    private static func copyPoint(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        guard let value = copyValue(element, attribute) else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    private static func copySize(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        guard let value = copyValue(element, attribute) else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    // MARK: 合成事件

    static func postClick(_ point: CGPoint, right: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        let button: CGMouseButton = right ? .right : .left
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                mouseCursorPosition: point, mouseButton: button)?.post(tap: .cghidEventTap)
        usleep(150_000)
        CGEvent(mouseEventSource: source, mouseType: right ? .rightMouseDown : .leftMouseDown,
                mouseCursorPosition: point, mouseButton: button)?.post(tap: .cghidEventTap)
        usleep(80_000)
        CGEvent(mouseEventSource: source, mouseType: right ? .rightMouseUp : .leftMouseUp,
                mouseCursorPosition: point, mouseButton: button)?.post(tap: .cghidEventTap)
    }

    static func postKey(_ code: CGKeyCode) {
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
        usleep(45_000)
        CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
    }
}

// MARK: - 往返调度（送出画布 → 等「标记」保存 → 收回来）

/// 一次完整的「在 iPad / iPhone 上手写」往返：
///
/// ```
/// 画布 → PNG → 临时文件 → Finder「标记」打开
///                            ↓（用户在 iPad 上写，点完成，保存/关窗）
/// 画布 ← 收图 ← 文件被改写 ← 监听（mtime + size + inode，稳定后再读）
/// ```
///
/// 判定「画完了」的技术选择（为什么不只看 mtime）：
/// - **只看 mtime** 会误判：其它进程 touch 一下也算变了；
/// - 所以要 **mtime / size / inode 三项都变**，再读内容确认是合法图片；
/// - 「标记」保存可能用**原子替换**（换 inode），所以只盯文件描述符会漏，必须每次重新 stat；
/// - 再加一层**稳定期**：连续 `settleDelay` 没有新变化才算写完，避免读到写一半的文件。
@MainActor
public final class MarkupRoundTrip: ObservableObject {

    public enum Phase: Equatable {
        case idle
        case opening          // 正在调起「标记」
        case waiting          // 「标记」已打开，等用户写完保存
        case imported         // 收到新图
        case failed(String)
    }

    public typealias Opener = @MainActor (URL) async -> Result<Void, FinderMarkup.Failure>

    /// 全局唯一实例：手稿面板在「标记」期间会收起关闭，
    /// 往返必须活在面板之外，否则收图回调会随着视图一起消失。
    public static let shared = MarkupRoundTrip()

    @Published public private(set) var phase: Phase = .idle
    /// 正在等回来的文件（用于界面显示进度）。
    @Published public private(set) var pendingFileName: String?

    private let opener: Opener
    private let directory: URL
    private let pollInterval: Duration
    private let settleDelay: Duration
    private let timeout: Duration

    private var task: Task<Void, Never>?
    private var fileURL: URL?
    private var failureHandler: (@MainActor (String) -> Void)?

    public init(opener: @escaping Opener = { await FinderMarkup.open($0) },
                directory: URL = MarkupRoundTrip.defaultDirectory,
                pollInterval: Duration = .milliseconds(400),
                settleDelay: Duration = .milliseconds(900),
                timeout: Duration = .seconds(600)) {
        self.opener = opener
        self.directory = directory
        self.pollInterval = pollInterval
        self.settleDelay = settleDelay
        self.timeout = timeout
    }

    nonisolated public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Lumora/MarkupRoundTrip", isDirectory: true)
    }

    public var isBusy: Bool {
        switch phase {
        case .opening, .waiting: return true
        default: return false
        }
    }

    /// 把这张画布送去「标记」；用户写完并保存后，`onImport` 会拿到新图。
    /// 打开失败（多半是缺「辅助功能」权限）时走 `onFailure`，让界面去提示。
    public func start(png: Data,
                      onImport: @escaping @MainActor (Data) -> Void,
                      onFailure: (@MainActor (String) -> Void)? = nil) {
        guard !isBusy else { return }
        cancel()
        failureHandler = onFailure

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            fail("创建临时目录失败：\(error.localizedDescription)")
            return
        }

        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let url = directory.appendingPathComponent("手稿-\(stamp).png")
        do {
            try png.write(to: url, options: .atomic)
        } catch {
            fail("写入画布图片失败：\(error.localizedDescription)")
            return
        }

        fileURL = url
        pendingFileName = url.lastPathComponent
        phase = .opening
        let baseline = Self.signature(of: url)

        task = Task { [weak self] in
            guard let self else { return }
            switch await self.opener(url) {
            case .failure(let failure):
                self.fail(failure.localizedDescription)
                return
            case .success:
                break
            }
            self.phase = .waiting

            let deadline = ContinuousClock.now.advanced(by: self.timeout)
            var latest = baseline
            var stableSince: ContinuousClock.Instant?

            while ContinuousClock.now < deadline {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: self.pollInterval)

                let current = Self.signature(of: url)
                guard let current else {
                    self.fail("画布图片不见了（可能被移走或删除）")
                    return
                }
                if current != latest {
                    latest = current
                    stableSince = ContinuousClock.now
                    continue
                }
                // 有变化过、且已经稳定下来 → 认为写完了
                if let since = stableSince,
                   ContinuousClock.now - since >= self.settleDelay {
                    guard let data = try? Data(contentsOf: url),
                          NSImage(data: data) != nil else {
                        self.fail("收到的不是有效图片")
                        return
                    }
                    onImport(data)
                    self.phase = .imported
                    self.pendingFileName = nil
                    self.cleanUp()
                    return
                }
            }
            self.fail("等待超时（超过 \(Int(self.timeout.components.seconds / 60)) 分钟）")
        }
    }

    public func cancel() {
        task?.cancel()
        task = nil
        if case .imported = phase {} else if case .failed = phase {} else { phase = .idle }
        pendingFileName = nil
        failureHandler = nil
        cleanUp()
    }

    /// 界面里点「知道了」重置状态。
    public func reset() {
        guard !isBusy else { return }
        phase = .idle
    }

    private func fail(_ message: String) {
        phase = .failed(message)
        pendingFileName = nil
        cleanUp()
        failureHandler?(message)
    }

    private func cleanUp() {
        if let url = fileURL {
            try? FileManager.default.removeItem(at: url)
        }
        fileURL = nil
        task = nil
    }

    // MARK: 文件签名

    /// 三项一起比：改动时间、大小、inode。原子保存会换 inode，只比 mtime 会漏。
    struct FileSignature: Equatable {
        var modified: Date?
        var size: Int?
        var inode: UInt64?
    }

    nonisolated static func signature(of url: URL) -> FileSignature? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return FileSignature(modified: attributes[.modificationDate] as? Date,
                             size: (attributes[.size] as? NSNumber)?.intValue,
                             inode: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value)
    }
}

#endif
