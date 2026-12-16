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
                Text(l10n.t("连接画笔设备"))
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
        .help(l10n.t("用 iPad / iPhone 连续互通速绘，或用 Sidecar 手写，或本机鼠标拖拽"))
    }
}

#if canImport(AppKit)
import AppKit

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
public final class PencilDeviceMenu: NSObject {
    public static let shared = PencilDeviceMenu()

    /// 菜单项标题（系统会用设备子菜单替换它）。
    public static let continuityTitle = "从 iPhone 或 iPad 添加"
    /// 系统识别的动作选择器（编译期校验，不手写字符串）。
    public static let continuityAction = #selector(ContinuitySelectorAnchor.readSelection(from:ofType:))

    private var onSketch: ((Data) -> Void)?
    private var importPanel: NSOpenPanel?

    // MARK: 构建菜单

    /// 「连接画笔设备」按钮弹出的菜单。
    public func makeMenu() -> NSMenu {
        let menu = NSMenu(title: "画笔设备")

        // 1) 系统项：`target = nil` 才会走响应链，也才会被 macOS 填充成设备列表。
        let continuity = NSMenuItem(title: Self.continuityTitle,
                                    action: Self.continuityAction,
                                    keyEquivalent: "")
        continuity.target = nil
        continuity.toolTip = "需要 iPhone / iPad 与 Mac 登录同一 Apple ID，并打开蓝牙与 Wi-Fi"
        menu.addItem(continuity)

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

    /// 在主菜单（编辑菜单之后）常驻一项，这是系统文档推荐的接法：
    /// macOS 会在显示菜单时把它替换成「从 iPhone 或 iPad 添加 ▸ 设备」。
    public static func installInMainMenu(_ mainMenu: NSMenu? = NSApp?.mainMenu) {
        guard let mainMenu else { return }
        // 已经装过就不重复添加。
        if menuContainsContinuityItem(mainMenu) { return }

        let item = NSMenuItem(title: continuityTitle, action: continuityAction,
                              keyEquivalent: "")
        item.target = nil

        // 优先挂到「编辑」菜单末尾（与系统行为一致），否则挂到「文件」菜单。
        let editTitles = ["编辑", "Edit"]
        let fileTitles = ["文件", "File"]
        if let edit = mainMenu.items.first(where: { editTitles.contains($0.title) }) {
            guard let submenu = edit.submenu else {
                mainMenu.addItem(item)
                return
            }
            submenu.addItem(.separator())
            submenu.addItem(item)
            return
        }
        if let file = mainMenu.items.first(where: { fileTitles.contains($0.title) }),
           let submenu = file.submenu {
            submenu.addItem(.separator())
            submenu.addItem(item)
            return
        }
        mainMenu.addItem(item)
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
