# Lumora 笔记文件格式规范

> 产品: Lumora PDF 书学习 AI 系统  
> 文件扩展名: `.lumora`  
> 格式: UTF-8 JSON（pretty-printed, sortedKeys）  
> 版本: schemaVersion 1

---

## 1. 设计原则

- **与 PDF 分离**：笔记文件独立于原始 PDF，绝不修改 PDF 内容。
- **单一文件承载全部用户数据**：手写笔迹、文字标注、笔记、书签、AI 对话、OCR 文本、目录全部存入一个 `.lumora`。
- **可扩展**：`schemaVersion` 字段支持未来迁移。
- **人类可读**：清晰 JSON，便于调试与手动查看。

---

## 2. 顶层结构 (`LumoraNotesFile`)

```json
{
  "schemaVersion": 1,
  "appVersion": "1.0.0",
  "pdfFileName": "机器学习基础教程.pdf",
  "pdfFilePath": "/Users/username/Documents/机器学习基础教程.pdf",
  "pdfPageCount": 72,
  "isScanned": false,
  "outline": [ /* OutlineItem[] */ ],
  "ocrTextByPage": { "7": "第一页识别文本…" },
  "annotations": [ /* Annotation[] */ ],
  "notes": [ /* Note[] */ ],
  "bookmarks": [ /* Bookmark[] */ ],
  "aiConversations": [ /* AIConversation[] */ ],
  "createdAt": "2026-12-14T08:00:00Z",
  "updatedAt": "2026-12-14T09:30:00Z"
}
```

| 字段 | 类型 | 说明 |
|------|------|------|
| `schemaVersion` | Int | 格式版本，当前为 1 |
| `appVersion` | String | 写入该文件的应用版本 |
| `pdfFileName` | String | 关联 PDF 文件名（仅 basename） |
| `pdfFilePath` | String? | 保存时的绝对路径（可能失效） |
| `pdfPageCount` | Int | 保存时 PDF 总页数 |
| `isScanned` | Bool | 是否为扫描版（经过 OCR） |
| `outline` | OutlineItem[] | 文档目录（原书签或 OCR 派生） |
| `ocrTextByPage` | [String:String] | 每页 OCR 文本，key 为 1-based 页码字符串 |
| `annotations` | Annotation[] | 手写/文字标注 |
| `notes` | Note[] | 笔记 |
| `bookmarks` | Bookmark[] | 书签 |
| `aiConversations` | AIConversation[] | AI 问答会话 |
| `createdAt` / `updatedAt` | String | ISO8601 时间戳 |

---

## 3. 子结构

### 3.1 OutlineItem（目录项，递归）

```json
{
  "id": "o3",
  "title": "第一章 机器学习概览",
  "level": 0,
  "pageNumber": 6,
  "hasBookmark": true,
  "hasNote": false,
  "isExpanded": true,
  "children": [ /* OutlineItem[] */ ]
}
```

### 3.2 Annotation（标注）

> **坐标规范（v1.1 更新）**：`points` 与 `anchor` 均使用**页面归一化坐标**，取值范围 0…1，原点为页面左上角。这样笔迹在滚动、缩放、以及 macOS / iPad 不同屏幕下都能准确锚定到同一页面位置，避免旧版“绝对像素坐标导致滚动后笔迹飘移”的问题。

```json
{
  "id": "ann_001",
  "pageNumber": 7,
  "kind": "ink",                 // ink | text
  "strokes": [
    {
      "id": "stroke_1",
      "points": [ { "x": 0.20, "y": 0.10 }, { "x": 0.24, "y": 0.11 } ],
      "colorHex": "#007AFF",
      "lineWidth": 2.5
    }
  ],
  "text": null,
  "anchor": { "x": 0.24, "y": 0.11 },
  "createdAt": "2026-12-14T08:15:00Z"
}
```

`anchor` 用于在其锚点旁悬挂 “Ask ChatGPT / write notes” 气泡。

### 3.3 Note（笔记）

```json
{
  "id": "note_001",
  "pageNumber": 7,
  "annotationId": "ann_001",
  "content": "这个定义很重要……",
  "source": "keyboard",          // keyboard | applePencil | photoUpload
  "imageDataBase64": null,
  "createdAt": "2026-12-14T08:20:00Z",
  "updatedAt": "2026-12-14T08:20:00Z"
}
```

> 若 `source == photoUpload`，手写草稿纸照片以 base64 存入 `imageDataBase64`。

### 3.4 Bookmark（书签）

```json
{ "id": "bm_001", "pageNumber": 6, "title": "第一章概览", "createdAt": "2026-12-14T08:10:00Z" }
```

### 3.5 AIConversation / AIMessage（AI 会话）

```json
{
  "id": "conv_001",
  "title": "关于正则化",
  "createdAt": "2026-12-14T09:00:00Z",
  "updatedAt": "2026-12-14T09:05:00Z",
  "messages": [
    {
      "id": "msg_1",
      "role": "user",             // user | assistant
      "content": "请解释 L1 与 L2 正则化区别",
      "timestamp": "2026-12-14T09:00:00Z",
      "model": null,
      "contextType": "annotation",// annotation | selection | page | null
      "contextId": "ann_001"
    },
    {
      "id": "msg_2",
      "role": "assistant",
      "content": "L1 产生稀疏解，L2 让权重变小……",
      "timestamp": "2026-12-14T09:00:05Z",
      "model": "gpt-4",
      "contextType": null,
      "contextId": null
    }
  ]
}
```

---

## 4. 存储与加载

- **保存**：`NotesStore.save(_:to:)` 使用 `JSONEncoder`（`.prettyPrinted, .sortedKeys`）原子写入。
- **加载**：`NotesStore.load(from:)` 使用 `JSONDecoder` 解码为 `LumoraNotesFile`，再 `ReaderState.applyNotesFile` 恢复。
- **命名建议**：与原 PDF 同名，扩展名换为 `.lumora`（`机器学习基础教程.lumora`）。

---

## 5. 扩展性

- 新增字段均为可选或带默认值时保持向后兼容。
- `schemaVersion` 升级时，在 `NotesService.load` 中按版本执行迁移。
