# Lumora 前端逻辑设计文档

> 产品: Lumora PDF 书学习 AI 系统  
> 平台: **macOS 原生 (SwiftUI + AppKit + PDFKit)**  
> 版本: 1.0  
> 角色: Feature Developer

---

## 1. 前端架构概览

前端为 **SwiftUI 原生界面**，全局状态由 `@Observable` 的 `AppState` 承载，通过 `.environment(store)` 注入视图树，子视图用 `@Environment(AppState.self)` 读取。布局遵循 Apple 人机界面指南：毛玻璃材质、SF Pro 系统字体、圆角、细腻阴影与弹簧动画。

### 1.1 核心视图层级

```
ContentView
├── HSplitView
│   ├── SidebarView                 (左侧边栏)
│   │   ├── 标题栏 (logo + "文档大纲")
│   │   ├── 分段选择器 (目录/缩略图/搜索)
│   │   ├── OutlineView             (书签目录，含展开箭头、页码、书签蓝点/笔记绿点)
│   │   ├── ThumbnailsView          (每页 PDFKit 缩略图，当前页蓝色描边)
│   │   └── SearchListView          (页内/全文搜索，结果点击跳转)
│   └── 主阅读区 ZStack
│       ├── PDFReaderView           (PDFKit 连续分页 + 右下角页码/缩放胶囊)
│       ├── DrawOverlayView         (手写画布，仅 Draw 激活时命中)
│       ├── AnnotationBubbleLayer   (Ask ChatGPT / write notes 气泡 + 关闭圆点)
│       └── ToolbarView             (右下角 Draw/文字/橡皮擦状态图标)
├── BottomSearchBarView             (底部 Safari 风格悬浮框 → 展开 AI 输入)
└── AiPanelView                     (ChatGPT 风格面板：底部拉起 / 右侧停靠)
```

---

## 2. 状态管理 (`AppState`)

`@Observable final class AppState` 持有全部状态与方法：

```swift
// 文档
var pdfInfo: PDFDocumentInfo
var document: PDFDocument?
var outline: [OutlineItem]
var isScanned: Bool
var currentPage: Int
var zoomScale: Double

// 外观
var theme: BackgroundTheme      // glass / white / chrome
var sidebarTab: SidebarTab      // outline / thumbnails / search

// 工具
var activeTool: ActiveTool      // none / draw / text / eraser
var toolEnabled: [ActiveTool: Bool]
var drawColor: Color; var drawLineWidth: Double

// 标注 / 笔记 / 书签
var annotations: [Annotation]
var notes: [Note]
var bookmarks: [Bookmark]
var selectedAnnotationID: String?

// 搜索
var searchQuery: String; var searchScope: SearchScope; var searchResults: [SearchResult]

// AI
var aiPanelMode: AiPanelMode    // collapsed / input / bottom / side
var conversations: [AIConversation]
var currentConversationID: String?
var quotedAnnotationText: String?

// 持久化
var notesFileURL: URL?; var isDirty: Bool
```

关键方法：`loadPDF`、`goToPage`、`zoom(by:)`、`toggleTool`、`addAnnotation`/`deleteAnnotation`、`addNote`/`updateNote`、`toggleBookmark`、`updateOutlineMarkers`、`runSearch`、`sendAiMessage`、`startOcr`/`refineOutlineWithAI`、`makeNotesFile`/`applyNotesFile`。

---

## 3. 关键交互逻辑

### 3.1 缩放（不显示按钮）
- `PDFKitView` 注册 `NSMagnificationGestureRecognizer`（双指）,并把 `scaleFactor` 同步到 `zoomScale`；
- 亦可通过菜单/设置说明的 **Ctrl + 滚轮** 方式；
- 界面**不显示缩放按钮**，仅在页面右下角胶囊与设置说明中提示。

### 3.2 连续分页 + 页间距
- `PDFView.displayMode = .singlePageContinuous`、`displaysPageBreaks = true`；
- `pageBreakMargins.bottom = ThemeStyle.contentGap (20)` 模拟 Chrome 页间距；
- `currentPage` 变化时 `pdfView.go(to: PDFDestination(...))` 跳转。

### 3.3 背景主题
- `BackgroundTheme` 三态：`glass`（毛玻璃）/ `white` / `chrome`；
- 阅读区背景由 `ThemeStyle.material(theme)` 与 `pdfView.backgroundColor` 共同呈现。

### 3.4 Draw 标注流程
1. 激活 Draw（工具栏图标高亮）→ `DrawOverlayView` 开始命中手势；
2. 拖动累积 `currentPoints`，`Canvas` 实时描边；
3. 抬笔 `commitStroke`：生成 `Annotation` 存入 `AppState`，记录页码与锚点；
4. 立即弹出 `AnnotationBubbleView`：`Ask ChatGPT`（引用到提问框）/ `write notes`（打开 `WriteNotesSheet`），下方红色小圆点关闭删除。

### 3.5 write notes
- `WriteNotesSheet`：多行文本 + 方式选择（打字 / Apple Pencil / 上传草稿纸照片）；
- 保存生成 `Note`，`updateOutlineMarkers` 令目录对应章节显示绿点。

### 3.6 底部搜索框 ↔ AI 面板
- `aiPanelMode == .collapsed`：显示 Safari 风格胶囊；
- 点击 → `.input`：展开 ChatGPT 风格多行输入（语音按钮、发送、关闭），带引用块；
- 发送 → `sendAiMessage` → `.bottom`：`AiPanelView` 以 `move(edge:.bottom)` 弹簧动画向上顶展开（左右/顶部留白）；
- 面板右缘渐淡箭头 → `.side`：停靠右侧栏，PDF 保持居中；
- 点击面板外遮罩 → `.collapsed`。

### 3.7 搜索（类似 Preview）
- `SearchListView` 提供“当前页 / 整个文档”分段；
- `PdfService.search` 用 `PDFDocument.findString` 聚合每页首个命中，生成 snippet；
- 点击结果 `goToPage` 跳转。

### 3.8 扫描版 OCR + 大模型整理
- `loadPDF` 中 `PdfService.detectScanned` 判定扫描版；
- `OcrService.parse` 后台逐页识别（原型为模拟进度），完成生成 outline；
- 识别不精准时菜单/AI 调用 `refineOutlineWithAI` → `OcrService.refineOutline` → `AiService.complete`。

---

## 4. Apple 高级 UI 规范

| 维度 | 规范 |
|------|------|
| 材质 | `.regularMaterial` / `.ultraThinMaterial` 毛玻璃，叠加白色描边高光 |
| 字体 | SF Pro（`-apple-system`），标题 semibold、正文 13pt、辅助 11pt |
| 圆角 | 页面 6pt；气泡/胶囊/面板 8–20pt |
| 阴影 | 页面 `black 8% r6 y2`；面板 `black 18% r24 y7` |
| 动画 | 弹簧 `spring(response:0.42–0.45, dampingFraction:0.82–0.85)` |
| 工具状态 | 激活 = 蓝底白字+阴影；未激活 = 浅灰；关闭 = 隐藏 |
| 标记 | 书签=蓝色 bookmark.fill；笔记=绿色 note.text |

---

## 5. 文件结构

```
macos/
├── Package.swift
├── build-app.sh
└── Sources/Lumora/
    ├── LumoraApp.swift          # @main + 菜单 + 窗口
    ├── AppState.swift           # 全局状态
    ├── Models.swift             # 领域模型
    ├── NotesFile.swift          # .lumora 格式
    ├── Utilities/{Theme,ColorHex}.swift
    ├── Services/{PdfService,NotesService,OcrService,AiService}.swift
    └── Views/
        ├── ContentView.swift
        ├── SettingsView.swift
        ├── ToolbarView.swift
        ├── Sidebar/ThumbnailsView.swift   # 含 SearchListView
        ├── PDF/PDFReaderView.swift
        ├── PDF/DrawOverlay.swift          # 含气泡与写笔记表单
        └── AI/{BottomSearchBarView,AiPanelView}.swift
```
