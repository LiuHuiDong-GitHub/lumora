#!/bin/bash
# 开发收尾（Development finish）—— 每次开发完成后的固定动作：
#
#   1. 编译检查   swift build
#   2. 自测       swift test（全部用例必须通过）
#   3. 打包       ./build-app.sh 产出 build/Lumora.app（含桌面启动器）
#                 + ditto 压缩成 build/dist/Lumora-<版本>-<时间>.zip
#   4. 提交       git add -A + git commit（本地仓库，不 push）
#
# 用法（在本仓库根目录，即 macos/ 下执行）：
#   ./scripts/finish-dev.sh                          # 全流程，自动生成提交信息
#   ./scripts/finish-dev.sh -m "fix: 修复笔记面板缩放"
#   ./scripts/finish-dev.sh --no-test                # 跳过测试（不推荐）
#   ./scripts/finish-dev.sh --no-package             # 只测试并提交，不打包
#   ./scripts/finish-dev.sh --no-commit              # 只打包不提交
#   ./scripts/finish-dev.sh --dry-run                # 只打印将要做什么
#
# 说明：构建产物（.build/、build/、*.app、.DS_Store）已被 .gitignore 忽略，
#      不会被提交；不要用 git add -f 绕过。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

COMMIT_MESSAGE=""
RUN_TESTS=1
RUN_PACKAGE=1
RUN_COMMIT=1
DRY_RUN=0

while [ $# -gt 0 ]; do
    case "$1" in
        -m|--message)
            shift
            [ $# -gt 0 ] || { echo "缺少提交信息内容"; exit 2; }
            COMMIT_MESSAGE="$1"
            ;;
        --no-test) RUN_TESTS=0 ;;
        --no-package) RUN_PACKAGE=0 ;;
        --no-commit) RUN_COMMIT=0 ;;
        --dry-run) DRY_RUN=1 ;;
        -h|--help)
            sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "未知参数: $1（用 --help 查看用法）"
            exit 2
            ;;
    esac
    shift
done

if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] 1) swift build"
    [ "$RUN_TESTS" -eq 1 ] && echo "[dry-run] 2) swift test"
    [ "$RUN_PACKAGE" -eq 1 ] && echo "[dry-run] 3) ./build-app.sh + zip 打包到 build/dist/"
    [ "$RUN_COMMIT" -eq 1 ] && echo "[dry-run] 4) git add -A && git commit"
    exit 0
fi

step() { printf '\n==> %s\n' "$1"; }

# ---------------------------------------------------------------- 0. git 仓库
step "检查本地 git 仓库"
if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "    本地仓库不存在，执行 git init"
    git -C "$ROOT" init -q
    git -C "$ROOT" symbolic-ref HEAD refs/heads/main 2>/dev/null || true
fi
echo "    仓库: $ROOT/.git  （分支 $(git -C "$ROOT" branch --show-current 2>/dev/null || echo main)）"

# ------------------------------------------------------------------ 1. 编译
step "编译（swift build）"
swift build 2>&1 | tail -3

# ------------------------------------------------------------------ 2. 自测
if [ "$RUN_TESTS" -eq 1 ]; then
    step "自测（swift test）"
    TEST_LOG="$(mktemp)"
    swift test >"$TEST_LOG" 2>&1 || true
    grep -E "error:" "$TEST_LOG" | head -20 || true
    if grep -qE "error:|with [1-9][0-9]* failures" "$TEST_LOG"; then
        echo "❌ 测试未通过，已中止打包与提交。"
        rm -f "$TEST_LOG"
        exit 1
    fi
    grep -E "Executed [0-9]+ tests, with 0 failures" "$TEST_LOG" | tail -1 || true
    rm -f "$TEST_LOG"
    echo "    ✅ 测试全部通过"
fi

# ------------------------------------------------------------------ 3. 打包
PACKAGE_PATH=""
if [ "$RUN_PACKAGE" -eq 1 ]; then
    step "打包 macOS .app（release）"
    ./build-app.sh 2>&1 | tail -6

    APP_DIR="$ROOT/build/Lumora.app"
    PLIST="$APP_DIR/Contents/Info.plist"
    VERSION="1.0.0"
    if [ -f "$PLIST" ]; then
        V=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST" 2>/dev/null || true)
        [ -n "${V:-}" ] && VERSION="$V"
    fi
    DIST_DIR="$ROOT/build/dist"
    mkdir -p "$DIST_DIR"
    STAMP="$(date +%Y%m%d-%H%M%S)"
    PACKAGE_PATH="$DIST_DIR/Lumora-${VERSION}-${STAMP}.zip"
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$PACKAGE_PATH"
    echo "    ✅ 产物: $APP_DIR"
    echo "    ✅ 压缩包: $PACKAGE_PATH"
fi

# ------------------------------------------------------------------ 4. 提交
if [ "$RUN_COMMIT" -eq 1 ]; then
    step "提交到本地仓库"
    if [ -z "$(git -C "$ROOT" status --porcelain)" ]; then
        echo "    没有需要提交的变更。"
    else
        git -C "$ROOT" add -A
        if [ -z "$COMMIT_MESSAGE" ]; then
            CHANGED=$(git -C "$ROOT" diff --cached --name-only | wc -l | tr -d ' ')
            SUMMARY="$(git -C "$ROOT" diff --cached --name-only | head -5 | paste -sd ', ' -)"
            COMMIT_MESSAGE="chore: 开发收尾（${CHANGED} 个文件：${SUMMARY:-无}）"
        fi
        git -C "$ROOT" commit -q -m "$COMMIT_MESSAGE"
        echo "    ✅ 已提交: $(git -C "$ROOT" log -1 --pretty='%h %s')"
    fi
fi

printf '\n🎉 开发收尾完成\n'
if [ -n "$PACKAGE_PATH" ]; then
    echo "   安装/运行: open \"$ROOT/build/Lumora.app\""
    echo "   分发压缩包: $PACKAGE_PATH"
fi
echo "   最近提交: $(git -C "$ROOT" log -1 --pretty='%h %ad %s' --date=short 2>/dev/null || echo '(尚未提交)')"
