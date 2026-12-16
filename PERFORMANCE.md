# Lumora 性能架构 · 完整链路分析与优化清单

> 团队：架构师 / 全栈 / UX / QA 共同评审。目标：在不牺牲"书内 RAG、AI 问答、随手批注"体验的前提下，
> 把「打开 → 阅读 → 缩放/滚动 → 批注 → 引用 → AI 问答 → 全书索引持久化」整条链路的延迟压到可感知阈值以下。

## 一、关键链路与时延预算

| 阶段 | 触发 | 关键成本 | 目标预算 | 现状对策 |
|------|------|----------|----------|----------|
| 打开 PDF | `open(url)` | `PDFDocument.parse` + 扫描判定 + 大纲 | < 300ms 出首屏 | 解析/扫描/大纲在 `Task.detached(.userInitiated)`，主线程只切 loading 态 |
| 首屏渲染 | `PDFView` 赋值 | CoreGraphics 页渲染 | 60fps | `scaleFactor` 150%、连续滚动、仅可见页 |
| 滚动/缩放 | bounds/scale 变化 | SwiftUI 全量重绘 | 60fps | `displayTick` 增量信号；虚拟页只算可见 rect |
| 手写批注 | 落笔 | 归一化坐标 + 重绘 | 跟手 | 页归一化坐标，避免屏幕像素依赖 |
| 引用截取 | `quoteAnnotation` | 整页渲染 1400px + Vision OCR | < 1.5s 出 chip | 后台渲染+OCR；文字层命中则零 OCR |
| AI 问答 | `sendAiMessage` | RAG 检索 + 流式 | 首 token < 1s | 关键词检索 + 30fps 节流刷新 |
| 全书 RAG 索引 | 打开后 | 逐页文本/OCR 切块 | 后台、可取消 | `Task.detached(.utility)`，逐页 progress，关闭即 cancel |
| 持久化 | 编辑后 | JSON 全量写 `.lumora` | 合并写 | 900ms 防抖 autosave |

## 二、已落地的优化（本轮）

1. **全书 RAG 索引后台化且可取消**：`ReaderState.startRagIndexingIfNeeded()` 使用 `.utility` 任务，
   逐页上报 `ragIndexProgress`；`closeDocument()`/切换文档时 `ragTask?.cancel()`，杜绝后台空转。
2. **索引持久化进 `.lumora`**：`pdfChunks` 首次建好后标记 `isDirty`，随防抖 autosave 一次落盘，
   二次打开直接 `applyNotesFile` 命中，**零重复 OCR**。
3. **引用 OCR 分级**：文字层/整页 OCR 缓存 → 命中即跳过 Vision；只有真正扫描页才跑区域/整页 OCR。
4. **悬浮提示零系统开销**：自绘 `TipBubble`（不用 `.help` 慢提示），且每按钮**每天仅一次**，
   悬停路径只有一次 0.5s `Task.sleep`，不进入布局热路径。
5. **AI 流式 30fps 节流**：`sendAiMessage` 中 `Date` 节流刷新，避免每 token 触发整列重排。
6. **RAG 检索有界**：`ragSearch(limit:)` 只回传 Top-N，注入 prompt 的上下文大小可控，防止超长请求。

## 三、优化待办（按优先级）

### P0（下一迭代必做）
- **增量 autosave**：当前每次保存全量序列化 `chunks`（整本书可达数百 KB→MB）。改为
  `ragIndex` 单独存储 + 内容哈希，仅索引变化时重写该段；笔记/批注走轻量文件。减少磁盘 IO 与主线程编码。
- **RAG 检索缓存**：为 `pdfChunks` 预建小写索引（`[String]`），检索时免去每块 `lowercased()`，
  把单次问答检索从 O(页数×长度) 降到 O(词数×命中)。索引随 `pdfChunks` 变更失效重建。
- **PDFView 锁竞争**：禁止在后台线程触碰屏幕上 `PDFView` 的 `page/CGPDF` 对象；OCR/索引一律
  自建 `PDFDocument(url:)`（已遵循），并在注释处显式约束，防止未来回归触发 CoreGraphics 递归锁。

### P1
- **向量化检索（语义 RAG）**：在关键词检索之上叠加本地嵌入（或调用模型 embedding），
  解决"同义不同词"召回；仍以关键词为兜底，保证离线可用。
- **分段语义化**：目前按空行/长度切块；升级为**按标题层级 + 段落语义**切块（利用 outline 标题边界），
  并给每条 chunk 打 `kind(text/figure/formula)` 标签，公式/图片走 OCR + 结构化（LaTeX/图注）。
- **首屏预热**：打开后预渲染当前页 ±1 页缩略图与文本块，滚动到新页时直接复用。

### P2
- **内存上限**：`chunks` 与缩略图设总量上限（如 64MB LRU），超限降级为按需重新切块。
- **AI 请求取消/降级**：切换会话或关闭面板时取消在途请求（`onTermination` 已支持，补 UI 触发点）。
- **多书并发索引**：后台索引加全局并发闸门（同时最多 1 本），避免 CPU 抢占影响当前书阅读。

## 四、验证手段
- 单测：`RAGIndexTests`（切块边界、检索排序、`.lumora` 兼容）、`AIQuoteContextTests`（区域/整页 OCR、引用内容）、
  `HoverTipOnceTests`（每日一次提示）。
- 离屏快照：`LUMORA_SNAPSHOT=1` 渲染关键屏，回归 UI 不崩。
- 构建：`swift build` / `./build-app.sh` 通过后方可交付。
