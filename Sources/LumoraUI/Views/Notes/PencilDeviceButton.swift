import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import LumoraCore

/// 手稿区底部居中的「连接画笔设备」按钮 —— 和 macOS 自带的图片编辑器一样：
/// 点开后是系统「从 iPhone 或 iPad 添加」菜单（速绘 / 拍照 / 扫描文档），
/// 由系统的连续互通（Continuity）列出附近的 iPad / iPhone。
///
/// 收到速绘图像后回调 `onSketch`，手稿画布把它铺在笔迹下面，
/// 于是 iPad 上钢笔画的东西就出现在手稿区并被记录进 `.lumora`。
public struct PencilDeviceButton: View {
    @ObservedObject private var l10n = L10n.shared
    private let onSketch: (Data) -> Void

    public init(onSketch: @escaping (Data) -> Void) {
        self.onSketch = onSketch
    }

    public var body: some View {
        Button {
            #if canImport(AppKit)
            PencilDeviceMenu.present(onSketch: onSketch)
            #endif
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "pencil.and.outline")
                    .font(.system(size: 11, weight: .semibold))
                Text(l10n.t("连接画笔设备"))
                    .font(.system(size: 11.5, weight: .medium))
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
        .help(l10n.t("用 iPad / iPhone 速绘，或在本机直接用鼠标拖拽画"))
    }
}

#if canImport(AppKit)
import AppKit

/// 系统连续互通画笔菜单的桥：`NSServicesMenuRequestor` 让 macOS 自动把
/// 「从 iPhone 或 iPad 添加」替换成附近设备列表（速绘 / 拍照 / 扫描），
/// 结果通过 `readSelection(from:ofType:)` 以 TIFF/PNG 交回来。
@MainActor
public final class PencilDeviceMenu: NSObject, NSServicesMenuRequestor {
    private var onSketch: ((Data) -> Void)?
    private static var retained: PencilDeviceMenu?

    /// 在当前鼠标位置弹出设备菜单。
    public static func present(onSketch: @escaping (Data) -> Void) {
        let menu = PencilDeviceMenu()
        menu.onSketch = onSketch
        retained = menu              // NSServicesMenuRequestor must outlive the popup
        menu.popUp()
    }

    private func popUp() {
        let menu = buildMenu()
        let location = NSEvent.mouseLocation
        if let window = NSApp.keyWindow, let view = window.contentView {
            let inWindow = window.convertPoint(fromScreen: location)
            menu.popUp(positioning: nil, at: view.convert(inWindow, from: nil), in: view)
        } else {
            menu.popUp(positioning: nil, at: location, in: nil)
        }
    }

    /// 手写的菜单：第一项交给系统（会被替换成设备子菜单），
    /// 其余是本机兜底入口，保证没有可用设备时也能导入速绘。
    func buildMenu() -> NSMenu {
        let menu = NSMenu(title: "画笔设备")

        let continuity = NSMenuItem(title: "从 iPhone 或 iPad 添加",
                                    action: #selector(PencilDeviceMenu.readSelection(from:ofType:)),
                                    keyEquivalent: "")
        continuity.target = self
        menu.addItem(continuity)

        let importItem = NSMenuItem(title: "从文件导入速绘…",
                                    action: #selector(importSketchFromFile),
                                    keyEquivalent: "")
        importItem.target = self
        menu.addItem(importItem)

        return menu
    }

    @objc private func importSketchFromFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic, .pdf]
        panel.message = "选择一张速绘 / 扫描图像插入手稿"
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url) else { return }
        deliver(data)
    }

    // MARK: NSServicesMenuRequestor

    @objc public func readSelection(from pboard: NSPasteboard,
                                    ofType type: NSPasteboard.PasteboardType) -> Bool {
        if let data = pboard.data(forType: type), deliver(data) { return true }
        for candidate in [NSPasteboard.PasteboardType.tiff, .png] {
            if let data = pboard.data(forType: candidate), deliver(data) { return true }
        }
        return false
    }

    @discardableResult
    private func deliver(_ data: Data) -> Bool {
        guard NSImage(data: data) != nil else { return false }
        // Normalise to PNG so the note payload stays small and portable.
        let png = NSImage(data: data).flatMap { img -> Data? in
            guard let tiff = img.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff) else { return nil }
            return rep.representation(using: .png, properties: [:])
        } ?? data
        onSketch?(png)
        return true
    }
}
#endif
