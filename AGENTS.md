# AGENTS.md — Lumora

本文件是仓库级的 AI 协作规则（Cursor 等编码代理会自动读取）。

## 角色分工
产品经理 / UI 设计师 / 用户体验师 / 架构师 / 全栈工程师 / 测试工程师 协同推进；每次改动都要
「设计意图 → 实现 → 自测」闭环。详细人格设定见 [`.ralphy/AGENTS.md`](./.ralphy/AGENTS.md)。

## ⚠️ 系统级规则：每次开发结束都要「打包 + 提交本地仓库」
任何代码改动完成后（自测通过为前提），**必须**执行：

```bash
./scripts/finish-dev.sh -m "<类型>: <简述>"
```

- 入口脚本：`./scripts/finish-dev.sh`（转发到 `macos/scripts/finish-dev.sh`）。
- **本地 git 仓库根目录是 `macos/`**，不要把工作区根目录初始化成 git 仓库。

脚本固定流水线：

1. `swift build` —— 零错误；
2. `swift test` —— 全部用例通过（失败即中止，不打包不提交）；
3. `./build-app.sh` —— 产出 `macos/build/Lumora.app`（并同步桌面启动器），
   `ditto` 压缩为 `macos/build/dist/Lumora-<版本>-<时间戳>.zip`；
4. `git add -A && git commit` —— 提交到**本地** git 仓库（不做 push）。

约束：

- 提交信息 `<类型>: <简述>`，类型 `feat` / `fix` / `refactor` / `chore` / `test` / `docs`。
- 不提交构建产物：`.build/`、`build/`、`*.app`、`.DS_Store`（`macos/.gitignore` 已覆盖），
  禁止 `git add -f` 绕过。
- 未经用户明确要求，不 `git push`、不改 git config、不重写历史。
- 仅当用户明确说“只改代码，不打包/不提交”时才可跳过，并在回复中说明。

## 常用命令

```bash
cd macos && swift build          # 编译
cd macos && swift test           # 全部测试
cd macos && ./build-app.sh       # 打包 .app
./scripts/finish-dev.sh          # 开发收尾（打包 + 提交本地仓库）
```
