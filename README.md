# Lumora — PDF 书学习 AI 系统

> 面向 macOS 的 PDF 电子书学习 AI 系统。像 macOS Preview 一样专业阅读，像 ChatGPT 一样智能学习。

![Lumora Logo](./logo.jpeg)

---

## 项目交付物

本项目包含**完整的产品文档**与**可编译运行的 macOS 原生前端 UI 原型**。

### 📄 产品与设计文档

| 文档 | 说明 |
|------|------|
| [`PRD.md`](./PRD.md) | 产品需求文档（Apple 高级产品经理视角梳理） |
| [`ARCHITECTURE.md`](./ARCHITECTURE.md) | 系统架构与后端设计（技术栈、数据流、OCR、AI 代理） |
| [`FRONTEND_LOGIC.md`](./FRONTEND_LOGIC.md) | 前端逻辑设计（SwiftUI 组件层级、状态管理、交互逻辑、样式规范） |
| [`NOTES_FORMAT.md`](./NOTES_FORMAT.md) | 笔记文件格式规范（`.lumora` JSON 格式，含完整类型定义） |

### 🎨 macOS 原生前端 UI 原型（SwiftUI + PDFKit）

[`macos/`](./macos/) 是一个 Swift Package，可直接用 `swift build` 编译，并通过 `build-app.sh` 打包为签名的 `.app`。已实现 Apple 级 UI：

- 左侧边栏：Document outline（目录，带书签蓝点/笔记绿点）+ Thumbnails（页面缩略图）+ 搜索结果列表
- PDFKit 连续分页阅读区，页间间距与 Chrome 一致，当前页蓝色描边，右下角页码/缩放胶囊
- 背景主题切换：毛玻璃 / Preview 白色 / Chrome 背景色（菜单栏 + 设置）
- 右下角工具栏：Draw / 文字标注 / 橡皮擦（激活/未激活状态色，关闭即隐藏）
- 底部 Safari 风格悬浮搜索框，点击展开 ChatGPT 风格 AI 输入面板（支持语音、标注引用）
- AI 问答面板：底部拉起展开 / 右侧栏停靠；点击面板外自动收回
- Draw 笔迹完成后弹出「Ask ChatGPT / write notes」气泡；笔迹可被橡皮擦擦除或点击下方红点删除
- 缩放：双指捏合 / Ctrl + 鼠标滚轮（界面不显示缩放按钮，仅设置说明中说明）
- 笔记与原 PDF 完全分离，所有数据存入本地 `.lumora` 文件

---

## 快速开始（macOS 原生原型）

```bash
cd macos

# 编译三模块（LumoraCore / LumoraUI / Lumora）
swift build

# 单元测试（笔记往返、示例文档生成、导航令牌、工具再启用等）
swift test

# 打包为签名的 .app
./build-app.sh

# 启动
open build/Lumora.app
```

**系统要求**：macOS 14.0+（Apple Silicon 与 Intel 均可），Xcode 15+ / Swift 5.9+。

> 首次启动显示欢迎页，可「打开 PDF」或点「打开示例文档」立即体验完整 UI（示例文档由 CoreGraphics 生成，含真实可搜索文本）。

---

## 开发收尾（打包 + 提交本地仓库）

每次开发结束、自测通过后，一条命令完成「编译 → 测试 → 打包 → 提交」：

```bash
./scripts/finish-dev.sh -m "feat: 浮层笔记面板"
# 等价：cd macos && ./scripts/finish-dev.sh -m "..."

# 其它用法
./scripts/finish-dev.sh --dry-run      # 只看流程不做改动
./scripts/finish-dev.sh --no-package   # 只测试并提交
./scripts/finish-dev.sh --no-commit    # 只打包不提交
```

产物：`macos/build/Lumora.app`（同时更新桌面启动器）与
`macos/build/dist/Lumora-<版本>-<时间戳>.zip`；提交只落在**本地** git 仓库
（仓库根目录是 `macos/`，不 push）。
该规则已写入 [`AGENTS.md`](./AGENTS.md)、[`.cursor/rules/dev-finish.mdc`](./.cursor/rules/dev-finish.mdc)
与 [`.ralphy/.agent-rules.md`](./.ralphy/.agent-rules.md)，AI 代理会自动遵循。

---

## 技术栈

- **桌面框架**：SwiftUI + AppKit（macOS 原生）
- **语言**：Swift 6
- **PDF 渲染**：PDFKit（连续分页、目录提取、文字搜索、缩略图）
- **手写绘制**：SwiftUI `Canvas`
- **状态管理**：`@Observable` + `@Environment`
- **OCR**：Vision 框架（原型已预留；扫描版后台解析 + GPT 目录整理）
- **AI**：OpenAI 兼容 GPT API（用户稍后提供 API Key）
- **本地存储**：`.lumora` 笔记文件（UTF-8 JSON，与 PDF 分离）
- **打包**：SwiftPM + `build-app.sh`（macOS `.app`）

---

## 产品核心特性

1. **电子书 + 扫描版双支持**：扫描版后台自动 OCR，可调用大模型整理目录
2. **专业阅读体验**：连续分页、目录、缩略图、精准文字搜索（页内/全文）
3. **多样化标注**：文字标注、手写 Draw、书签、笔记（打字 / Apple Pencil / 草稿纸照片）
4. **AI 辅助学习**：底部悬浮输入框、语音识别、ChatGPT 风格问答面板、标注引用提问
5. **笔记与 PDF 分离**：所有数据存于本地 `.lumora` 文件，不污染原文件
6. **Apple 级设计**：毛玻璃、系统字体、精细动画、符合 macOS 人机界面指南

---

## 里程碑

| 阶段 | 周期 | 交付物 |
|------|------|--------|
| 一 | 1-4 周 | SwiftUI UI、PDFKit 阅读器、左侧边栏 |
| 二 | 5-8 周 | Draw/文字标注、搜索、AI 问答集成 |
| 三 | 9-12 周 | 笔记系统、OCR 扫描版、本地 `.lumora` 文件 |
| 四 | 13-16 周 | 性能优化、UI 打磨、测试、打包发布 |

后续版本规划：iPad 版（Apple Pencil 原生支持、iCloud 同步）。

---

## 说明

- 当前原型为**可编译运行的 macOS 原生 SwiftUI App**（非网页版），采用 `LumoraCore / LumoraUI / Lumora` 三模块分层架构，为 iPad 版复用预留（详见 [`ARCHITECTURE.md`](./ARCHITECTURE.md)）。PDF 页面由 PDFKit 渲染；未加载真实 PDF 时显示欢迎页。
- AI 问答目前为**模拟占位**（未配置真实 GPT API Key 时回显演示内容），待接入用户提供的 GPT API 接口即可。
- 详细的架构与后端设计见 [`ARCHITECTURE.md`](./ARCHITECTURE.md)。
