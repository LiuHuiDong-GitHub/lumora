import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import LumoraCore

/// 手稿区底部居中的「连接画笔设备」按钮 —— 与 macOS 自带图片编辑器一致：
/// 点开后是「从 iPhone 或 iPad 添加」（系统连续互通会列出附近的 iPad / iPhone：
/// 速绘 / 拍照 / 扫描），并把结果通过响应链交给 `NSServicesMenuRequestor`。
///
/// 关键点（以前连不上设备的原因）：连续互通只会注入到 **target 为 nil、动作是
/// `readSelection(from:ofType:)`、且响应链上真的有实现者** 的菜单项。之前把
/// target 设成了菜单对象本身（不在响应链里），系统就不会填设备列表。
public struct PencilDeviceButton: View {
    @ObservedObject private var l10n = L10n.shared
    private let connectionStatus: String?
    private let onConnectLiveInk: (() -> Void)?
    private let onSketch: (Data) -> Void

    public init(connectionStatus: String? = nil,
                onConnectLiveInk: (() -> Void)? = nil,
                onSketch: @escaping (Data) -> Void) {
        self.connectionStatus = connectionStatus
        self.onConnectLiveInk = onConnectLiveInk
        self.onSketch = onSketch
    }

    public var body: some View {
        Button {
            if let onConnectLiveInk {
                onConnectLiveInk()
            } else {
                #if canImport(AppKit)
                PencilDeviceMenu.shared.present(onSketch: onSketch)
                #endif
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "pencil.and.outline")
                    .font(.system(size: 11, weight: .semibold))
                Text(connectionStatus ?? l10n.t("连接画笔设备"))
                    .font(.system(size: 11.5, weight: .medium))
                Image(systemName: connectionStatus == nil ? "chevron.down" : "antenna.radiowaves.left.and.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(l10n.t("用 iPad / iPhone 连续互通速绘，或用 Sidecar 手写，或本机鼠标拖拽"))
    }
}

#if canImport(AppKit)
import AppKit

/// 主菜单常驻器（见 `PencilDeviceMenu.startMainMenuInstaller()`）。
@MainActor
public final class ContinuityMenuInstaller: NSObject, NSMenuDelegate {
    public static let shared = ContinuityMenuInstaller()

    private var observers: [NSObjectProtocol] = []
    static var debugLogging = ProcessInfo.processInfo.environment["LUMORA_MENU_DEBUG"] != nil

    static func log(_ message: String) {
        guard debugLogging else { return }
        let line = "[continuity] " + message + "\n"
        FileHandle.standardError.write(Data(line.utf8))
        // 用 LaunchServices 启动时拿不到 stderr，同时写一份到 /tmp 方便核查。
        let url = URL(fileURLWithPath: "/tmp/lumora_continuity.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
    private var isInstalling = false
    private var needsRetry = false
    private var started = false

    public func start() {
        guard !started else { return }
        started = true

        let center = NotificationCenter.default
        // SwiftUI 重建主菜单时会增删菜单项 —— 这是最可靠的“重建完毕”信号。
        observers.append(center.addObserver(forName: NSMenu.didAddItemNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleInstall() }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleInstall() }
        })
        observers.append(center.addObserver(forName: NSApplication.didUpdateNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleInstall() }
        })
        scheduleInstall()
    }

    func scheduleInstall() {
        guard !isInstalling else { needsRetry = true; return }
        isInstalling = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isInstalling = false
            self.installNow()
            if self.needsRetry {
                self.needsRetry = false
                self.scheduleInstall()
            }
        }
    }

    private func installNow() {
        guard let mainMenu = NSApp?.mainMenu else {
            Self.log("主菜单还没建好，稍后重试")
            return
        }
        // 菜单结构是别人的，我们只补一项；顺便把自己挂成代理，显示前再兜一次。
        if mainMenu.delegate !== self { mainMenu.delegate = self }
        if let item = ensureContinuityItem(in: mainMenu) {
            let host = mainMenu.items.first { $0.submenu?.items.contains(item) == true }?.title ?? "顶级"
            Self.log("已把「\(item.title)」装进主菜单（\(host)），设备子菜单：\(item.submenu == nil ? "未注入" : "已注入")")
        }
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard let item = ensureContinuityItem(in: menu) else { return }
        Self.log("主菜单将要显示，设备子菜单：\(item.submenu == nil ? "未注入" : "已注入")")
    }

    /// 幂等：主菜单里没有那一项就补上（优先「编辑」菜单，其次「文件」）。
    @discardableResult
    func ensureContinuityItem(in mainMenu: NSMenu) -> NSMenuItem? {
        if let existing = Self.findContinuityItem(in: mainMenu) {
            Self.dedupeContinuityItems(in: mainMenu)
            if existing.title.hasPrefix("<<") || existing.title.isEmpty {
                existing.title = PencilDeviceMenu.continuityTitle
            }
            return existing
        }

        // identifier + target=nil 都齐了，系统才会把它换成设备子菜单。
        let item = PencilDeviceMenu.makeContinuityItem()

        // 系统接管可能留下 `<<Import From Device - unlocalized>>` 这种占位标题。
        defer {
            if let found = Self.findContinuityItem(in: mainMenu), found.title.hasPrefix("<<") {
                found.title = PencilDeviceMenu.continuityTitle
            }
        }

        for title in ["编辑", "Edit", "文件", "File"] {
            if let host = mainMenu.items.first(where: { $0.title == title }), let submenu = host.submenu {
                submenu.addItem(.separator())
                submenu.addItem(item)
                return item
            }
        }
        mainMenu.addItem(item)
        return item
    }

    /// 主菜单里被系统接管的那一项的设备子菜单（系统只往菜单栏的菜单里注入，
    /// 手稿里的弹窗拿不到，所以这里借过来用）。
    /// 测试用：直接注入一份「系统设备列表」，不必真的去开菜单栏。
    public var debugOverrideSystemSubmenu: NSMenu?

    public func systemDeviceSubmenu() -> NSMenu? {
        if let debugOverrideSystemSubmenu { return debugOverrideSystemSubmenu }
        guard let mainMenu = NSApp?.mainMenu,
              let item = Self.findContinuityItem(in: mainMenu),
              let submenu = item.submenu, !submenu.items.isEmpty else { return nil }
        return submenu
    }

    /// 同一菜单里如果既有系统接管的项、又有我们补的项，只保留系统那份
    /// （带设备子菜单的那个），免得出现一个点了没反应的“死”菜单项。
    static func dedupeContinuityItems(in mainMenu: NSMenu) {
        func prune(_ menu: NSMenu) {
            let family = menu.items.filter { isContinuityChild($0) }
            if family.count > 1 {
                let keeper = family.first { $0.submenu != nil } ?? family[0]
                for item in family where item !== keeper {
                    menu.removeItem(item)
                }
            }
            for item in menu.items { if let sub = item.submenu { prune(sub) } }
        }
        prune(mainMenu)
    }

    /// 体检：把「编辑」菜单里所有项（标题 / identifier / action / 是否有子菜单）打出来，
    /// 用来确认系统有没有注入、以及我们有没有重复添加。
    public func dumpMainMenu() {
        guard let mainMenu = NSApp?.mainMenu else { Self.log("dump：没有主菜单"); return }
        for top in mainMenu.items {
            guard let sub = top.submenu else { continue }
            let hasDevice = sub.items.contains { Self.isContinuityChild($0) }
            if !hasDevice { continue }
            Self.log("dump：\(top.title) 菜单")
            for item in sub.items {
                let injected = item.submenu.map { "子菜单(\($0.items.count))" } ?? "-"
                Self.log("  · 「\(item.title)」id=\(item.identifier?.rawValue ?? "nil") "
                         + "action=\(item.action.map(NSStringFromSelector) ?? "nil") \(injected)")
            }
        }
    }

    /// 体检：真的把菜单打开一次，看系统有没有把那一项换成设备子菜单。
    /// （选单注入只发生在菜单「显示」时，安装时看不到。）
    public func probeSystemInjection(attempt: Int = 0) {
        guard let mainMenu = NSApp?.mainMenu,
              let item = Self.findContinuityItem(in: mainMenu),
              let host = mainMenu.items.first(where: { $0.submenu?.items.contains(item) == true }),
              let menu = host.submenu else {
            Self.log("体检：主菜单里找不到该项")
            return
        }

        NSApp?.activate(ignoringOtherApps: true)
        if NSApp?.keyWindow == nil, attempt < 20 {
            NSApp?.windows.first(where: { $0.isVisible })?.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self.probeSystemInjection(attempt: attempt + 1)
            }
            return
        }

        let handler = NSApp?.target(forAction: PencilDeviceMenu.continuityAction, to: nil, from: nil)
        Self.log("体检开始：响应链处理者=" + (handler.map { String(describing: type(of: $0)) } ?? "nil")
                 + "；关键窗口=" + ((NSApp?.keyWindow != nil) ? "有" : "无")
                 + "；identifier=" + (item.identifier?.rawValue ?? "nil")
                 + "；App 是否前台=\(NSApp?.isActive == true ? "是" : "否")")

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let injected = item.submenu
            Self.log("体检结果：设备子菜单 \(injected == nil ? "未注入" : "已注入")"
                     + (injected.map { "（\($0.items.map(\.title).joined(separator: " / "))）" } ?? ""))
            menu.cancelTracking()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                Self.log("关闭后复查：设备子菜单 \(item.submenu == nil ? "未注入" : "已注入")"
                         + "；可用=\(item.isEnabled)")
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 120, y: 120), in: NSApp?.keyWindow?.contentView)
    }

    /// 系统接管后会**改名、甚至换掉 action**（换成 `readSelectionFromPasteboard:`），
    /// 所以识别一项要看多个特征；但只看「这一项」，绝不能把它所在的父菜单算进来
    /// （否则整个「编辑」菜单都会被当成连续互通项）。
    static func isContinuityChild(_ item: NSMenuItem) -> Bool {
        if item.identifier == NSMenuItem.importFromDeviceIdentifier { return true }
        if item.action == PencilDeviceMenu.continuityAction { return true }
        if let action = item.action,
           NSStringFromSelector(action) == "readSelectionFromPasteboard:" { return true }
        let title = item.title.lowercased()
        return title.contains("iphone") || title.contains("ipad")
    }

    static func findContinuityItem(in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if isContinuityChild(item) { return item }
            if let submenu = item.submenu, let found = findContinuityItem(in: submenu) {
                return found
            }
        }
        return nil
    }


}

/// 只用来取到系统要求的选择器 `readSelectionFromPasteboard:ofType:`，
/// 让 `#selector` 在编译期就校验协议方法名。
final class ContinuitySelectorAnchor: NSObject, NSServicesMenuRequestor {
    /// 必须显式绑定 ObjC 选择器：Swift 默认会生成 `readSelectionFrom:ofType:`，
    /// 而系统（连续互通）认的是 `readSelectionFromPasteboard:ofType:`。
    @objc(readSelectionFromPasteboard:ofType:)
    func readSelection(from pboard: NSPasteboard,
                       ofType type: NSPasteboard.PasteboardType) -> Bool { false }
}

/// 连续互通画笔菜单：所有「设备」通路都在这里。
///
/// 1. **从 iPhone 或 iPad 添加** —— 系统菜单项（target = nil，走响应链，
///    动作 `readSelection(from:ofType:)`）。macOS 会把这一项换成附近设备的
///    子菜单（速绘 / 拍照 / 扫描），结果交给实现 `NSServicesMenuRequestor`
///    的响应者（这里是 AppController，它常驻响应链末端）。
/// 2. **从剪贴板粘贴速绘** —— 通用剪贴板（在 iPhone/iPad 上「拷贝」图像）。
/// 3. **从文件导入速绘…** —— 隔空投送 / 文件 App 的兜底。
/// 4. **iPad 边栏（Sidecar）实时手写** —— 直接在手稿区写，笔迹实时出现。
@MainActor
public final class PencilDeviceMenu: NSObject, NSMenuDelegate {
    /// 是否是本 App 造的连续互通项（弹窗里用）。
    static func isContinuityMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == continuityAction || item.identifier == NSMenuItem.importFromDeviceIdentifier
    }

    public static let shared = PencilDeviceMenu()

    /// 菜单项标题（系统会用设备子菜单替换它）。
    public static let continuityTitle = "从 iPhone 或 iPad 添加"
    /// 系统识别的动作选择器（编译期校验，不手写字符串）。
    public static let continuityAction = #selector(ContinuitySelectorAnchor.readSelection(from:ofType:))

    /// 造一个「连续互通」菜单项。两件事缺一不可：
    /// 1. `identifier = NSMenuItem.importFromDeviceIdentifier`
    ///    （AppKit 里注明 `// Continuity Camera menu item.`，系统靠它认这一项）；
    /// 2. `target = nil` + 系统动作名，走响应链交给 `NSServicesMenuRequestor`。
    public static func makeContinuityItem() -> NSMenuItem {
        let item = NSMenuItem(title: continuityTitle, action: continuityAction, keyEquivalent: "")
        item.identifier = NSMenuItem.importFromDeviceIdentifier
        item.target = nil
        item.toolTip = "需要 iPhone / iPad 与 Mac 登录同一 Apple ID，并打开蓝牙与 Wi-Fi"
        return item
    }

    private var onSketch: ((Data) -> Void)?
    private var importPanel: NSOpenPanel?

    // MARK: 构建菜单

    /// 「连接画笔设备」按钮弹出的菜单。
    public func makeMenu() -> NSMenu {
        let menu = NSMenu(title: "画笔设备")
        menu.delegate = self
        menu.autoenablesItems = false

        // 1) 系统项：带连续互通 identifier，macOS 会把这一项换成附近设备子菜单。
        menu.addItem(Self.makeContinuityItem())

        menu.addItem(.separator())

        // 2) 通用剪贴板粘贴（iPhone / iPad 上拷贝图像后直接粘进来）。
        let paste = NSMenuItem(title: "从剪贴板粘贴速绘",
                               action: #selector(pasteSketchFromClipboard),
                               keyEquivalent: "v")
        paste.keyEquivalentModifierMask = [.command, .shift]
        paste.target = self
        menu.addItem(paste)

        // 3) 文件导入（隔空投送 / 文件 App）。
        let importItem = NSMenuItem(title: "从文件导入速绘…",
                                    action: #selector(importSketchFromFile),
                                    keyEquivalent: "")
        importItem.target = self
        menu.addItem(importItem)

        menu.addItem(.separator())

        // 4) Sidecar：真正实时的 iPad + Apple Pencil 手写。
        let sidecar = NSMenuItem(title: "用 iPad 边栏（Sidecar）实时手写…",
                                 action: #selector(showSidecarHelp),
                                 keyEquivalent: "")
        sidecar.target = self
        menu.addItem(sidecar)

        let diagnose = NSMenuItem(title: "连不上设备？查看排查步骤…",
                                  action: #selector(showTroubleshooting),
                                  keyEquivalent: "")
        diagnose.target = self
        menu.addItem(diagnose)

        return menu
    }

    // MARK: 菜单显示时检查系统注入

    /// 系统会在菜单显示前把「从 iPhone 或 iPad 添加」换成设备子菜单。
    /// 如果没换（附近没有设备 / 系统不给注入），在这里补一条说明，
    /// 用户就知道不是点坏了。
    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard let continuity = menu.items.first(where: { Self.isContinuityMenuItem($0) }) else { return }
        // 弹窗如果没被系统注入，就把「编辑」菜单里系统给的设备列表复制过来，
        // 这样点「连接画笔设备」也能直接看到附近设备（和图片编辑器一样）。
        if continuity.submenu == nil,
           let systemSubmenu = ContinuityMenuInstaller.shared.systemDeviceSubmenu() {
            let mirrored = NSMenu(title: continuity.title)
            for item in systemSubmenu.items {
                if let copy = item.copy() as? NSMenuItem { mirrored.addItem(copy) }
            }
            if !mirrored.items.isEmpty { continuity.submenu = mirrored }
        }
        let injected = continuity.submenu != nil
        ContinuityMenuInstaller.log("弹窗显示，设备子菜单：\(injected ? "已注入" : "未注入")")
        let hintTitle = "系统还没给设备列表：先打开菜单栏「编辑 ▸ 从 iPhone 或 iPad 添加」一次"
        if !injected {
            if !menu.items.contains(where: { $0.title == hintTitle }) {
                let hint = NSMenuItem(title: hintTitle, action: nil, keyEquivalent: "")
                hint.isEnabled = false
                if let index = menu.items.firstIndex(of: continuity) {
                    menu.insertItem(hint, at: index + 1)
                }
            }
        } else {
            menu.items.removeAll { $0.title == hintTitle }
        }
    }

    /// 在主菜单（编辑菜单之后）常驻一项，这是系统文档推荐的接法：
    /// macOS 会在显示菜单时把它替换成「从 iPhone 或 iPad 添加 ▸ 设备」。
    public static func installInMainMenu(_ mainMenu: NSMenu? = NSApp?.mainMenu) {
        guard let mainMenu else { return }
        ContinuityMenuInstaller.shared.ensureContinuityItem(in: mainMenu)
    }

    /// 主菜单常驻器：SwiftUI 会频繁重建 `NSApp.mainMenu`（.commands 里的状态一变
    /// 就重建），一次性注入会被冲掉 —— 之前的「看不到设备列表」就是这么来的。
    /// 这里监听菜单变化 + App 激活，缺了就补，并把自身挂成主菜单代理，
    /// 保证菜单显示前一定存在那一项。
    public static func startMainMenuInstaller() {
        ContinuityMenuInstaller.shared.start()
    }

    static func menuContainsContinuityItem(_ menu: NSMenu) -> Bool {
        for item in menu.items {
            if item.action == continuityAction { return true }
            if let sub = item.submenu, menuContainsContinuityItem(sub) { return true }
        }
        return false
    }

    // MARK: 弹出

    public func present(onSketch: @escaping (Data) -> Void) {
        self.onSketch = onSketch
        // 菜单显示时刷新一次（系统会在这时把第一项换成设备子菜单）。
        let menu = makeMenu()
        let location = NSEvent.mouseLocation
        if let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView {
            let inWindow = window.convertPoint(fromScreen: location)
            menu.popUp(positioning: nil, at: view.convert(inWindow, from: nil), in: view)
        } else {
            menu.popUp(positioning: nil, at: location, in: nil)
        }
    }

    // MARK: 兜底通路

    @objc private func pasteSketchFromFileOrClipboard() { pasteSketchFromClipboard() }

    @objc func pasteSketchFromClipboard() {
        let pasteboard = NSPasteboard.general
        guard let data = Self.imageData(from: pasteboard) else {
            NSSound.beep()
            alert(message: "剪贴板里没有图像",
                  info: "在 iPhone 或 iPad 上长按图片 →「拷贝」，等一两秒后在这里粘贴即可。")
            return
        }
        deliver(data)
    }

    @objc func importSketchFromFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, .pdf]
        panel.message = "选择一张速绘 / 扫描图像插入手稿"
        importPanel = panel
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url,
                  let data = try? Data(contentsOf: url) else {
                self?.importPanel = nil
                return
            }
            Task { @MainActor in
                self?.deliver(data)
                self?.importPanel = nil
            }
        }
    }

    @objc func showSidecarHelp() {
        alert(message: "在 iPad 上实时手写",
              info: """
              1. iPad 与 Mac 登录同一 Apple ID，打开 Wi-Fi 与蓝牙。
              2. Mac 菜单栏「控制中心 ▸ 屏幕镜像 / 显示器 ▸ 添加显示器 ▸ 你的 iPad」（Sidecar）。
              3. 在 iPad 上用 Apple Pencil 直接在手稿区写 —— 笔迹会实时出现在这笔记录里，
                 压感粗细也会跟着变。
              4. 若只是偶尔速绘，用「从 iPhone 或 iPad 添加」并把设备拿起来画完点完成。
              """)
    }

    @objc func showTroubleshooting() {
        alert(message: "「从 iPhone 或 iPad 添加」里没有设备？",
              info: """
              连续互通由 macOS 系统提供，需要同时满足：
              1. iPhone / iPad 与 Mac 登录**同一个 Apple ID**；
              2. 两端都打开 **Wi‑Fi + 蓝牙**（不需要连同一个网络），并且彼此在附近；
              3. iPhone / iPad 打开「接力」（设置 ▸ 通用 ▸ 隔空播放与接力 ▸ 接力）；
              4. 设备已解锁、屏幕亮着；Mac 的「允许在这台 Mac 和 iCloud 设备之间使用 Handoff」已勾选；
              5. Lumora 需要以正常的 .app 形式运行（不是命令行裸跑），且首次使用把手绘设备靠近 Mac。
              仍然不行时，用下面两条不依赖系统的通路：
              · 在 iPhone / iPad 上把速绘或截图「拷贝」，回到手稿区按 ⌘V；
              · 用隔空投送把图片发到 Mac，直接拖进手稿画布。
              """)
    }

    private func alert(message: String, info: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    // MARK: 数据

    /// 从剪贴板取图像（PNG / TIFF / HEIC 皆可），并归一化成 PNG。
    static func imageData(from pasteboard: NSPasteboard) -> Data? {
        let candidates: [NSPasteboard.PasteboardType] = [
            .png, .tiff,
            NSPasteboard.PasteboardType("public.heic"),
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("com.compuserve.gif")
        ]
        for type in candidates {
            if let data = pasteboard.data(forType: type), NSImage(data: data) != nil {
                return pngData(from: data)
            }
        }
        // 通用剪贴板里也可能只有「图片对象」而不是原始数据。
        if let image = NSImage(pasteboard: pasteboard),
           let tiff = image.tiffRepresentation {
            return pngData(from: tiff)
        }
        return nil
    }

    /// 统一转成 PNG，既小又跨平台。
    public static func pngData(from data: Data) -> Data {
        guard let image = NSImage(data: data), let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return data }
        return png
    }

    private func deliver(_ data: Data) {
        onSketch?(Self.pngData(from: data))
    }
}
#endif
