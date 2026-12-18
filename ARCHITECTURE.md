# Lumora 系统架构

> PDF 书学习 AI 系统 · macOS（原生 SwiftUI）+ 未来 iPad  
> 版本: 2.0（模块化重构版）

---

## 1. 总体分层

为满足「Mac 规范架构」并「为后续 iPad 版复用」，项目采用 SwiftPM 多模块分层。三层之间依赖单向向下，**平台无关的核心与共享 UI 可被 iPad 直接复用**，只有最薄的一层「PDF 表面 + App 入口」按平台各自实现。

```
┌───────────────────────────────────────────────┐
│ Lumora (可执行 / macOS 外壳)                      │
│  · App 入口、菜单、文件面板 (AppKit)               │
│  · PDFKitSurface (NSViewRepresentable)           │
│  · 页面锚定墨迹层 DrawOverlay / 气泡 / 写笔记      │
└───────────────▲───────────────────────────────┘
                │ 依赖
┌───────────────┴───────────────────────────────┐
│ LumoraUI (共享 SwiftUI 视图 + 设计系统)            │
│  · Sidebar / Outline / Thumbnails / Search       │
│  · BottomSearchBar / AiPanel / Toolbar / Settings│
│  · Lumora 设计令牌、Brand、通用组件                │
└───────────────▲───────────────────────────────┘
                │ 依赖
┌───────────────┴───────────────────────────────┐
│ LumoraCore (平台无关领域层, 无 SwiftUI/AppKit)     │
│  · Models（含 .lumora 文件结构）                  │
│  · ReaderState（@Observable 单一状态机）           │
│  · Services：NotesStore / AIService /            │
│    OCRService / PDFKitDocumentService            │
│  · SampleDocumentFactory（CoreGraphics/CoreText）│
└───────────────────────────────────────────────┘
```

| 模块 | 平台 | 是否被 iPad 复用 |
|------|------|------------------|
| `LumoraCore` | 全部 | ✅ 完全复用（零平台依赖） |
| `LumoraUI` | 全部（跨平台 SwiftUI） | ✅ 视图复用，仅个别 `.help()` 在 iPad 为 no-op |
| `Lumora` | macOS | ❌ 对照实现；iPad 版仅重写这一层（`UIViewRepresentable` + Pencil） |

> PDFKit 在 iOS 上同样可用，因此 `PDFKitDocumentService`（目录、扫描检测、缩略图、全文搜索）在 iPad 端可直接复用；只有 `PlatformImage`（NSImage/UIImage）通过 `#if canImport` 区分。

---

## 2. 关键设计

### 2.1 单一状态源 `ReaderState.shared`
早期版本 `App` 与 `AppController` 各自 `new AppState()`，导致「打开 PDF 写进了另一个实例」的严重 bug。现在全应用共享 `ReaderState.shared`（`@MainActor @Observable`），菜单、文件面板、视图读取同一实例。

### 2.2 滚动 / 导航 —— 令牌化
- 滚动：PDFView 的 `PDFViewPageChanged` 通知回写 `currentPage`（只读同步，不触发跳转）。
- 跳转：大纲 / 缩略图 / 搜索调用 `navigate(to:)`，生成新的 `PageNavRequest` 令牌；`updateNSView` **仅在令牌 id 变化时**执行 `go(to:)`。
- 结果：普通状态变化（输入、悬停、绘制）**不再把页面拽回顶部**，滚动流畅。

### 2.3 缩放
- 捏合：交由 `PDFView` 原生放大，读 `PDFViewScaleChanged` 仅更新显示读数。
- **Ctrl + 滚轮**：`ZoomScrollPDFView` 重写 `scrollWheel` 处理 Control 修饰键。

### 2.4 页面锚定墨迹（修复“笔迹飘移”）
- 墨迹点以**页面归一化坐标（0…1，左上原点）**存储（见 NOTES_FORMAT.md）。
- `PDFSurfaceBridge` 负责 页面坐标 ↔ 覆盖层坐标 的映射（处理 PDFView 左下原点与 SwiftUI 左上的翻转、滚动偏移、缩放）。
- 滚动 / 缩放时通过 `displayTick` 触发重绘，笔迹始终贴合所在页面。

### 2.5 工具可再启用
工具图标可见性与激活态分离：右下角常驻「工具菜单」可随时显示/隐藏任一工具、选择笔迹颜色；关闭的工具不会“消失后无法找回”。

---

## 3. 目录结构

```
macos/
├── Package.swift                # 三模块 + 测试
├── build-app.sh                 # 打包 .app（含 AppIcon.icns 生成）
├── Sources/
│   ├── LumoraCore/              # 领域层（public API，可测试、可复用）
│   │   ├── Models.swift, Enums.swift, ReaderState.swift
│   │   ├── SampleDocumentFactory.swift
│   │   └── Services/{NotesStore,AIService,OCRService,PDFKitDocumentService}.swift
│   ├── LumoraUI/                # 共享 SwiftUI
│   │   ├── DesignSystem.swift, ColorHex.swift
│   │   ├── Resources/logo.jpeg
│   │   └── Views/{Sidebar,AI,Common,Settings}
│   └── Lumora/                  # macOS 外壳
│       ├── LumoraApp.swift (App + AppController 菜单/文件面板)
│       └── Reader/{ReaderView,PDFKitSurface,PDFSurfaceBridge,
│                    DrawOverlayView,AnnotationBubbleView,WriteNotesSheet,Snapshot}
└── Tests/LumoraCoreTests/       # 单元测试（7 项）
```

---

## 4. 构建 / 运行 / 测试

```bash
cd macos
swift build                 # 编译三模块
swift test                  # 单元测试
./build-app.sh              # 打包 build/Lumora.app
open build/Lumora.app
```

调试可设 `LUMORA_SNAPSHOT=1` 运行可执行文件，会把关键界面离屏渲染到 `/tmp/snap_*.png`（无需屏幕录制权限，用于自测）。

---

## 5. iPad 版规划（复用路径）

1. 新增 `LumoraPad` target：依赖 `LumoraCore` + `LumoraUI`。
2. PDF 表面：写 `PDFSurface` 的 `UIViewRepresentable`（内部仍是 `PDFView`），复用 `PDFKitDocumentService`。
3. 墨迹层：复用 `PDFSurfaceBridge` 的坐标思路，手势换成 `DragGesture` + Apple Pencil（`PencilKit` 或自绘）。
4. 布局：`NavigationSplitView` 承载 `SidebarView`；AI 面板沿用 `AiPanelView`。
5. 设计语言由 `LumoraUI` 的 `Lumora` 设计令牌保证一致。
