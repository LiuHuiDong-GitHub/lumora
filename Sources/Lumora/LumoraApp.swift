import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LumoraCore
import LumoraUI

@main
struct LumoraApp: App {
    @NSApplicationDelegateAdaptor(AppController.self) private var appDelegate
    @State private var store = ReaderState.shared

    var body: some Scene {
        WindowGroup("Lumora") {
            ReaderView()
                .environment(store)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 1200, height: 800)
        .commands {
            LumoraFileCommands()
            LumoraEditCommands()
            LumoraSidebarCommands()
            LumoraToolCommands()
            LumoraSettingsCommands()
            LumoraAICommands()
            LumoraHelpCommands()
        }

        WindowGroup("设置", id: "settings") {
            SettingsView().environment(ReaderState.shared)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 480, height: 420)

        WindowGroup("Keyboard Shortcuts", id: "help") {
            HelpWindowView()
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 460, height: 480)
    }

    init() {
        if let img = Brand.nsLogo {
            let rounded = RoundedIcon.make(img)
            DispatchQueue.main.async { NSApplication.shared.applicationIconImage = rounded }
        }
        // Headless self-test hooks (see Snapshot / ScanTool).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            ScanTool.runIfRequested()
            Snapshot.runIfRequested()
        }
    }
}

// MARK: - File menu

struct LumoraFileCommands: Commands {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var recents = RecentDocuments.shared

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(l10n.t("打开 PDF…")) { AppController.shared.openPDF() }
                .keyboardShortcut("o", modifiers: [.command])

            Menu(l10n.t("打开最近 PDF")) {
                let items = recents.existing
                if items.isEmpty {
                    Button(l10n.t("无最近文件")) {}
                        .disabled(true)
                } else {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, url in
                        Button(url.deletingPathExtension().lastPathComponent) {
                            Task { @MainActor in ReaderState.shared.open(url: url) }
                        }
                    }
                    Divider()
                    Button(l10n.t("清除菜单")) { recents.clear() }
                }
            }

            Divider()
            Button(l10n.t("打开示例文档")) { ReaderState.shared.loadSample() }
            Divider()
            Button(l10n.t("保存笔记文件…")) { AppController.shared.saveNotes() }
                .keyboardShortcut("s", modifiers: [.command])
                .disabled(!ReaderState.shared.isDirty && ReaderState.shared.notes.isEmpty)
            Button(l10n.t("载入笔记文件…")) { AppController.shared.loadNotes() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button(l10n.t("关闭文档")) { ReaderState.shared.closeDocument() }
                .keyboardShortcut("w", modifiers: [.command])
        }
    }
}

// MARK: - Edit menu (standard macOS shortcuts)

struct LumoraEditCommands: Commands {
    @ObservedObject private var l10n = L10n.shared

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button(l10n.t("查找…")) { ReaderState.shared.openSearch() }
                .keyboardShortcut("f", modifiers: [.command])
        }
    }
}

// MARK: - View / sidebar menu

struct LumoraSidebarCommands: Commands {
    @ObservedObject private var l10n = L10n.shared

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button(l10n.t("显示目录")) { ReaderState.shared.showSidebarTab(.outline) }
                .keyboardShortcut("1", modifiers: [.command])
            Button(l10n.t("显示缩略图")) { ReaderState.shared.showSidebarTab(.thumbnails) }
                .keyboardShortcut("2", modifiers: [.command])
            Button(l10n.t("搜索")) { ReaderState.shared.showSidebarTab(.search) }
                .keyboardShortcut("3", modifiers: [.command])
            Button(l10n.t("显示 / 隐藏侧边栏")) { ReaderState.shared.toggleSidebar() }
                .keyboardShortcut("0", modifiers: [.command])
            Divider()
        }
    }
}

// MARK: - Appearance & tools menu

struct LumoraToolCommands: Commands {
    @ObservedObject private var l10n = L10n.shared

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Menu(l10n.t("阅读背景")) {
                backgroundButton(.glass, l10n.t("毛玻璃"))
                backgroundButton(.white, l10n.t("白色"))
                backgroundButton(.chrome, l10n.t("暗灰"))
            }
            Divider()
            Menu(l10n.t("标注工具")) {
                Button(l10n.t("手写标注")) { ReaderState.shared.tapTool(.draw) }
                Button(l10n.t("添加文字")) { ReaderState.shared.tapTool(.text) }
                Button(l10n.t("橡皮擦")) { ReaderState.shared.tapTool(.eraser) }
                Divider()
                Button(l10n.t("退出当前工具")) { ReaderState.shared.exitTool() }
                Button(l10n.t("全部收起")) { ReaderState.shared.collapseAllTools() }
            }
        }
    }

    private func backgroundButton(_ theme: BackgroundTheme, _ title: String) -> some View {
        Button {
            ReaderState.shared.theme = theme
        } label: {
            if ReaderState.shared.theme == theme {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

// MARK: - Settings

struct LumoraSettingsCommands: Commands {
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(l10n.t("设置…")) { openWindow(id: "settings") }
                .keyboardShortcut(",", modifiers: [.command])
        }
    }
}

// MARK: - AI menu

struct LumoraAICommands: Commands {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var study = StudyGuideCenter.shared

    var body: some Commands {
        if study.isMathBook {
            CommandMenu(l10n.t("AI 导学")) {
                Button(l10n.t("开始数学能力评估")) { study.open() }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button(l10n.t("重新生成测试题")) { study.generate() }
                    .disabled(study.isBusy)
            }
        }
    }
}

// MARK: - Help

struct LumoraHelpCommands: Commands {
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button(l10n.t("快捷键")) { openWindow(id: "help") }
                .keyboardShortcut(KeyEquivalent("?"), modifiers: [.command])
        }
    }
}

/// AppKit bridge for file open / save panels.
@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    static let shared = AppController()
    override init() { super.init() }

    func openPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            Task { @MainActor in ReaderState.shared.open(url: url) }
        }
    }

    /// Open PDFs delivered by Finder / Dock "Open With" / drag onto the icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let pdf = urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) else { return }
        Task { @MainActor in ReaderState.shared.open(url: pdf) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 连续互通：在主菜单常驻「从 iPhone 或 iPad 添加」。macOS 会在显示菜单时
        // 把它替换成附近 iPad / iPhone 的子菜单 —— 前提是响应链上真的有人实现
        // `NSServicesMenuRequestor`，也就是下面那个 extension（AppController 常驻
        // 响应链末端）。SwiftUI 会重建主菜单，所以用常驻器自动补回。
        // 连续互通是走 Services 的：App 必须先声明自己能接收哪些粘贴板类型，
        // 系统才会把附近的 iPhone / iPad 作为可用的「服务提供者」列出来。
        NSApp.registerServicesMenuSendTypes([.png, .tiff],
                                            returnTypes: [.png, .tiff, .pdf, .fileURL])

        PencilDeviceMenu.startMainMenuInstaller()

        // 自测钩子：LUMORA_INK_ADVERTISE=1 时开机就广播手稿同步服务。
        if ProcessInfo.processInfo.environment["LUMORA_INK_ADVERTISE"] != nil {
            LumoraUI.InkSyncService.shared.start { strokes in
                LumoraUI.InkSyncService.log("回调送达 \(strokes.count) 笔")
            }
        }

        // 自测钩子：LUMORA_INK_REVERSE_TEST=1 时，连上 iPad 后反向推一帧笔迹。
        if ProcessInfo.processInfo.environment["LUMORA_INK_REVERSE_TEST"] != nil {
            Task { @MainActor in
                for _ in 0..<40 {
                    if LumoraUI.InkSyncService.shared.connectedPeerName != nil { break }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                guard LumoraUI.InkSyncService.shared.connectedPeerName != nil else {
                    LumoraUI.InkSyncService.log("反向测试：没有设备连接")
                    return
                }
                let strokes = [LumoraCore.Stroke(
                    points: [LumoraCore.Point(x: 0.2, y: 0.25), LumoraCore.Point(x: 0.7, y: 0.6)],
                    colorHex: "#34C759", lineWidth: 3)]
                LumoraUI.InkSyncService.shared.sendCurrent(strokes)
                LumoraUI.InkSyncService.log("反向测试：已向 iPad 推送 1 笔")
            }
        }

        // 体检钩子：LUMORA_MENU_PROBE=1 时打开一次菜单，确认系统是否注入设备子菜单。
        if ProcessInfo.processInfo.environment["LUMORA_MENU_PROBE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                ContinuityMenuInstaller.shared.dumpMainMenu()
                ContinuityMenuInstaller.shared.probeSystemInjection()
            }
        }
    }

    /// Flush any pending debounced auto-save before the app quits.
    func applicationWillTerminate(_ notification: Notification) {
        ReaderState.shared.flushAutosave()
    }

    func saveNotes() {
        guard ReaderState.shared.isDirty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(NotesStore.fileExtension)!]
        panel.nameFieldStringValue =
            (ReaderState.shared.pdfInfo.fileName as NSString).deletingPathExtension + ".lumora"
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    try NotesStore.save(ReaderState.shared.makeNotesFile(), to: url)
                    ReaderState.shared.notesFileURL = url
                    ReaderState.shared.isDirty = false
                } catch {
                    print("保存失败：\(error)")
                }
            }
        }
    }

    func loadNotes() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(NotesStore.fileExtension)!]
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    let file = try NotesStore.load(from: url)
                    ReaderState.shared.applyNotesFile(file)
                } catch {
                    print("读取失败：\(error)")
                }
            }
        }
    }
}

// MARK: - 连续互通（iPhone / iPad 速绘、拍照、扫描）

extension AppController: NSServicesMenuRequestor {
    /// 协议里的标准方法（`readSelectionFromPasteboard:`）——系统两种都可能调。
    @objc(readSelectionFromPasteboard:)
    func readSelection(from pboard: NSPasteboard) -> Bool {
        for type in [NSPasteboard.PasteboardType.png, .tiff] + (pboard.types ?? []) {
            if let data = pboard.data(forType: type), NSImage(data: data) != nil {
                let png = PencilDeviceMenu.pngData(from: data)
                Task { @MainActor in ReaderState.shared.receiveContinuitySketch(png) }
                return true
            }
        }
        return false
    }

    /// 系统通过连续互通把图像交给我们（速绘 / 拍照 / 扫描文档）。
    /// 直接铺进手稿并写回 `.lumora`，不需要用户再点任何东西。
    // 选择器必须写成 `readSelectionFromPasteboard:ofType:` —— 这是连续互通
    // 唯一认的动作名（Swift 默认生成的是 readSelectionFrom:ofType:，系统会忽略）。
    @objc(readSelectionFromPasteboard:ofType:)
    func readSelection(from pboard: NSPasteboard,
                       ofType type: NSPasteboard.PasteboardType) -> Bool {
        guard let data = pboard.data(forType: type) ?? pboard.data(forType: .tiff)
                ?? pboard.data(forType: .png),
              NSImage(data: data) != nil else { return false }
        let png = PencilDeviceMenu.pngData(from: data)
        Task { @MainActor in
            ReaderState.shared.receiveContinuitySketch(png)
        }
        return true
    }
}
