import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import LumoraCore

/// 手稿区底部居中的「连接 iPad / iPhone 画笔」按钮 —— 风格与 macOS
/// 图片编辑器/快速查看里的标注按钮一致（铅笔圆标 + 下拉箭头）。
///
/// 点开后系统会把「编辑」菜单里常驻的「从 iPhone 或 iPad 添加」一项
/// 换成附近设备的子菜单（速绘 / 拍照 / 扫描文档）；选设备并完成后，
/// 带笔迹的图片通过响应链回传到本 Mac 的 `NSServicesMenuRequestor`
///（`AppController`），直接铺进手稿画布。
///
/// 实现依据（与第三方 App 无法调用系统「Annotate on iOS Device」Markup
/// 私有框架不同，这是 Apple 对第三方 App 开放的等效通道）：
///   1. 菜单项带 `identifier = NSMenuItem.importFromDeviceIdentifier`
///      —— AppKit 头文件注明这是 Continuity Camera 菜单项，系统才会注入设备；
///   2. `target = nil`，动作 `readSelectionFromPasteboard:ofType:` —— 走响应链，
///      系统才把子菜单换成附近设备；
///   3. 响应链上常驻实现 `NSServicesMenuRequestor` 的对象（AppController），
///      系统才会把回传图片交给 App。
///
/// 实时压感手写：在 Mac 屏幕上开启 Sidecar（控制中心 → 显示器 → iPad），
/// 将本画布窗口移到 iPad 上，即可用 Apple Pencil 直接在画布上书写，
/// 压感粗细实时跟随；无需额外安装任何 iOS 软件。
public struct PencilDeviceButton: View {
    @ObservedObject private var l10n = L10n.shared
    private let onSketch: (Data) -> Void

    public init(onSketch: @escaping (Data) -> Void) {
        self.onSketch = onSketch
    }

    public var body: some View {
        Button {
            #if canImport(AppKit)
            PencilDeviceMenu.shared.present(onSketch: onSketch)
            #endif
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "pencil.and.outline")
                    .font(.system(size: 11, weight: .semibold))
                Text(l10n.t("连接 iPad / iPhone"))
                    .font(.system(size: 11.5, weight: .medium))
                Image(systemName: "chevron.down")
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
        .help(l10n.t("用系统连续互通从 iPhone / iPad 插入速绘 / 拍照 / 扫描，铺进手稿画布；\n实时压感手写请开启 Sidecar，将本窗口移到 iPad 上直接用 Apple Pencil 书写"))
    }
}

#if canImport(AppKit)
import AppKit

/// 连续互通画笔菜单：菜单项由系统在显示时替换成附近设备子菜单。
@MainActor
public final class PencilDeviceMenu: NSObject {
    public static let shared = PencilDeviceMenu()

    /// 菜单项标题（系统会用设备子菜单替换它）。
    public static let continuityTitle = "从 iPhone 或 iPad 添加"
    /// 系统识别的动作选择器：`readSelectionFromPasteboard:ofType:`。
    public static let continuityAction = #selector(ContinuitySelectorAnchor.readSelection(from:ofType:))

    /// 造一个「连续互通」菜单项。两件事缺一不可：
    /// 1. `identifier = NSMenuItem.importFromDeviceIdentifier`
    ///    （AppKit 头文件注明这是 Continuity Camera 菜单项，系统靠它认这一项）；
    /// 2. `target = nil`，走响应链，系统才会把它换成设备子菜单。
    public static func makeContinuityItem() -> NSMenuItem {
        let item = NSMenuItem(title: continuityTitle, action: continuityAction, keyEquivalent: "")
        item.identifier = NSMenuItem.importFromDeviceIdentifier
        item.target = nil
        item.toolTip = "需要 iPhone / iPad 与 Mac 登录同一 Apple ID，并打开蓝牙与 Wi-Fi"
        return item
    }

    private var onSketch: ((Data) -> Void)?
    private var importPanel: NSOpenPanel?

    // MARK: 构建菜单（点开「连接 iPad / iPhone」时弹出）

    public func makeMenu() -> NSMenu {
        let menu = NSMenu(title: "画笔设备")
        menu.autoenablesItems = false

        // 1) 系统项：系统会在显示时把它换成附近设备子菜单。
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
        let sidecar = NSMenuItem(title: "用 iPad 边栏实时手写（Sidecar）…",
                                 action: #selector(showSidecarHelp),
                                 keyEquivalent: "")
        sidecar.target = self
        menu.addItem(sidecar)

        return menu
    }

    // MARK: 弹出

    /// 把系统「编辑」菜单在鼠标位置弹出来：连续互通项就在里面，
    /// macOS 显示菜单时会把附近设备（iPad / iPhone）填进它的子菜单。
    public func present(onSketch: @escaping (Data) -> Void) {
        self.onSketch = onSketch
        // 确保「编辑」菜单里有那一项（SwiftUI 会重建菜单）。
        ContinuityMenuInstaller.shared.ensureContinuityItem()

        NSApp.activate(ignoringOtherApps: true)
        let target = NSApp.mainMenu?.item(withTitle: "编辑")?.submenu
            ?? NSApp.mainMenu?.item(withTitle: "Edit")?.submenu
            ?? makeMenu()
        let location = NSEvent.mouseLocation
        if let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView {
            let inWindow = window.convertPoint(fromScreen: location)
            target.popUp(positioning: nil, at: view.convert(inWindow, from: nil), in: view)
        } else {
            target.popUp(positioning: nil, at: location, in: nil)
        }
    }

    /// 兜底菜单：系统没给设备列表时也能干活（粘贴 / 导入 / Sidecar）。
    @objc func popUpFallbackMenu() {
        makeMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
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
              2. Mac 菜单栏「控制中心 ▸ 显示器 ▸ 添加显示器 ▸ 你的 iPad」（Sidecar）。
              3. 把本手稿窗口移到 iPad 画面上，用 Apple Pencil 直接在画布上书写，
                 压感粗细实时跟随；无需额外安装任何 iOS 软件。
              4. 若只是偶尔速绘，用「从 iPhone 或 iPad 添加」并把设备拿起来画完点完成。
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

    /// 从剪贴板取图像（PNG / TIFF / HEIC / JPEG / GIF 均可），并归一化成 PNG。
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

/// 主菜单常驻器：SwiftUI 会频繁重建 `NSApp.mainMenu`，一次性注入会被冲掉，
/// 这里在弹出时保证「编辑」菜单里一定有连续互通项。
@MainActor
public final class ContinuityMenuInstaller: NSObject {
    public static let shared = ContinuityMenuInstaller()


    /// 系统接管后会改名、甚至换掉 action，所以识别一项要看多个特征；
    /// 但只看「这一项」，绝不能把所在父菜单算进来。
    public static func isContinuityChild(_ item: NSMenuItem) -> Bool {
        if item.identifier == NSMenuItem.importFromDeviceIdentifier { return true }
        if item.action == PencilDeviceMenu.continuityAction { return true }
        if let action = item.action,
           NSStringFromSelector(action) == "readSelectionFromPasteboard:" { return true }
        let title = item.title.lowercased()
        return title.contains("iphone") || title.contains("ipad")
    }

    /// 查找某菜单树里的连续互通项（按 identifier / action 双特征识别）。
    public static func findContinuityItem(in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if isContinuityChild(item) { return item }
            if let submenu = item.submenu, let found = findContinuityItem(in: submenu) {
                return found
            }
        }
        return nil
    }

    /// 某菜单里是否包含连续互通项。
    public static func menuContainsContinuityItem(_ menu: NSMenu) -> Bool {
        findContinuityItem(in: menu) != nil
    }

    private var observers: [NSObjectProtocol] = []

    /// 启动常驻器：SwiftUI 会频繁重建 NSApp.mainMenu，每次重建后都要补回连续互通项。
    public func start() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSMenu.didAddItemNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ensureContinuityItem() }
        })
        observers.append(center.addObserver(forName: NSApplication.didUpdateNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ensureContinuityItem() }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ensureContinuityItem() }
        })
        ensureContinuityItem()
    }

    /// 幂等：确保某个菜单（或整棵主菜单）里有连续互通项，并把它挂上菜单代理。
    @discardableResult
    public static func ensureContinuityItem(in menu: NSMenu) -> NSMenuItem {
        // 目标菜单本身就是「编辑」：直接补在末尾。
        if let existing = menu.items.first(where: { isContinuityChild($0) }) {
            if menu.delegate !== ContinuityMenuHook.hook { menu.delegate = ContinuityMenuHook.hook }
            return existing
        }
        if menu.title == "编辑" || menu.title == "Edit" {
            menu.addItem(.separator())
            let item = PencilDeviceMenu.makeContinuityItem()
            menu.addItem(item)
            if menu.delegate !== ContinuityMenuHook.hook { menu.delegate = ContinuityMenuHook.hook }
            return item
        }
        // 主菜单：找到「编辑」子菜单补进去。
        for title in ["编辑", "Edit"] {
            if let host = menu.items.first(where: { $0.title == title }), let submenu = host.submenu {
                return ensureContinuityItem(in: submenu)
            }
        }
        let item = PencilDeviceMenu.makeContinuityItem()
        menu.addItem(item)
        return item
    }

    /// 防止「加项 → 触发菜单刷新 → 再加项」的递归。
    private var isEnsuring = false
    func withoutRetrigger(_ body: () -> Void) {
        guard !isEnsuring else { return }
        isEnsuring = true
        body()
        isEnsuring = false
    }

    public func ensureContinuityItem(in mainMenu: NSMenu? = NSApp?.mainMenu) {
        guard let mainMenu else { return }
        withoutRetrigger { _ = Self.ensureContinuityItem(in: mainMenu) }
    }
}

/// NSMenu 的代理协议是非隔离的，而常驻器是 @MainActor —— 用这个薄壳把它们接起来。
final class ContinuityMenuHook: NSObject, NSMenuDelegate {
    static let hook = ContinuityMenuHook()

    func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            _ = ContinuityMenuInstaller.ensureContinuityItem(in: menu)
        }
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

#endif
