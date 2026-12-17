# Lumora 手稿同步（iPad / iPhone 端）

用 Apple Pencil 在 iPad 上写字，笔迹**实时**同步到 Mac 版 Lumora 的「手稿」面板，
并随笔记一起存进 `.lumora` 文件。

技术栈：**PencilKit**（笔迹）+ **MultipeerConnectivity**（附近设备直连，局域网、
MCSession 加密、不经过任何服务器）。

```
Mac 版 Lumora（手稿面板 · 接收端）
        ⇅  MultipeerConnectivity（服务类型 lumora-ink-v1）
iPad / iPhone：Lumora 手稿同步（PencilKit · Apple Pencil · 发送端）
```

## 目录

| 文件 | 作用 |
| --- | --- |
| `LumoraInkCompanion/LumoraInkCompanionApp.swift` | 手写界面 + PencilKit ↔ 协议模型互转 |
| `LumoraInkCompanion/PencilCanvas.swift` | `PKCanvasView` 包装（Apple Pencil 压感/倾斜） |
| `LumoraInkCompanion/CompanionConnection.swift` | 浏览附近 Mac、邀请、发送笔迹快照 |
| `Info.plist` | `NSLocalNetworkUsageDescription` + `NSBonjourServices` |
| `make_xcodeproj.py` | 生成 `LumoraInkCompanion.xcodeproj`（本仓库不用 XcodeGen） |

协议与模型：`../Sources/LumoraCore/InkSyncProtocol.swift`、`../Sources/LumoraCore/InkModel.swift`
两端共用同一份定义（iPad 端直接编进 App，不链接 framework）。

## 构建与运行

```bash
cd macos/ipad
python3 make_xcodeproj.py            # 生成 Xcode 工程（改源文件列表后需重跑）
open LumoraInkCompanion.xcodeproj    # 选自己的 Team + 真机/模拟器运行
```

命令行构建（模拟器）：

```bash
cd macos/ipad
xcodebuild -project LumoraInkCompanion.xcodeproj \
           -scheme LumoraInkCompanion \
           -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' \
           -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

真机需要在 Xcode 里选自己的开发者账号（`CODE_SIGN_STYLE = Automatic`）。

## 使用步骤

1. Mac 上打开任意 PDF → 打开「write notes」面板 → 切到「手稿」页签；
2. 鼠标停到手稿区，底部出现「连接画笔设备」，点一下开始广播；
3. iPad 打开「Lumora 手稿同步」，点「连接 Mac」（同一 Apple ID 非必需，同一 Wi-Fi 即可）；
4. 首次连接两端都会请求**本地网络**权限，选「允许」；
5. 在 iPad 上用 Apple Pencil 书写 —— Mac 手稿区实时出现笔迹，并自动保存。

同步语义：双端交换**整张图画快照**（带自增 `revision` 与 `senderID`），
幂等覆盖，断线重连/丢帧都不会出现笔迹错乱。速率限制 30 帧/秒。

- **iPad → Mac**：Apple Pencil 一落笔就推一帧，Mac 手稿画布实时覆盖 + 自动保存；
- **Mac → iPad**：在 Mac 手稿画布上用鼠标/触控板画，iPad 画布同步出现同样笔迹；
- **清空**：任一端的「清空」都会把空快照推给对方；
- **回声抑制**：两端都用 `senderID` + 各自独立的单调版本号，不会互相弹回；
- **面板关闭也不丢**：Mac 手稿面板关着时收到的快照会缓存，下次打开面板自动补齐。

## 排错

| 现象 | 处理 |
| --- | --- |
| Mac 上一直「没等到 iPad」 | 两端需在同一 Wi-Fi；先在「系统设置 ▸ 隐私与安全性 ▸ 本地网络」里把 Lumora 打开 |
| iPad 找不到 Mac | 关掉 Mac 的 VPN / 代理，确认防火墙没有拦截 Lumora |
| 连上但不出现笔迹 | Mac 手稿面板需保持打开（面板关闭就不再写入） |
| 想用系统「连续互通速绘」 | 手稿面板底部的「连接画笔设备」仍保留系统菜单（编辑 ▸ 从 iPhone 或 iPad 添加） |
