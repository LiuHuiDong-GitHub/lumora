#!/bin/bash
# 对测试图执行：右键 → Q → K → Enter → M → Enter（Mac 的 Quick Actions ▸ Markup）
#
# 用法：
#   bash scripts/markup_click.sh                 # 自动定位测试图并执行
#   bash scripts/markup_click.sh --here          # 用“当前鼠标位置”右键（把鼠标悬停在图片上再运行）
#   bash scripts/markup_click.sh 812 446         # 指定屏幕坐标右键
#   bash scripts/markup_click.sh --dry           # 只打印将要点击的位置，不发任何事件
#
# 可调环境变量：
#   MARKUP_FILE   测试图路径（默认 /tmp/markup_room/lumora_markup_test.png）
#   STEP_MS       按键间隔毫秒（默认 500；菜单反应慢就调大到 700~900）
#
# 首次运行会在 /tmp/.lumora_poster 编译一个几十行的事件小工具。
# 注意：发合成鼠标/键盘事件需要「辅助功能」权限 —— 第一次运行系统会弹窗，
#       允许你当前用的终端（Terminal / iTerm / Cursor 的终端）即可。
set -u

FILE="${MARKUP_FILE:-/tmp/markup_room/lumora_markup_test.png}"
STEP_MS="${STEP_MS:-500}"
MODE="auto"

case "${1:-}" in
  --here) MODE="here" ;;
  --dry)  MODE="dry" ;;
  "")     MODE="auto" ;;
  *)      if [ $# -ge 2 ]; then MODE="xy"; CLICK_X="$1"; CLICK_Y="$2"; else MODE="auto"; fi ;;
esac

# ---------- 1. 编译事件工具（一次即可，之后复用） ----------
POSTER=/tmp/.lumora_poster
if [ ! -x "$POSTER" ]; then
  SRC=/tmp/.lumora_poster.swift
  cat > "$SRC" <<'SWIFT'
import CoreGraphics
import Foundation

// poster <mode> ...
//   poster at <x> <y> <step_ms>   —— 在坐标右键，然后 Q/K/Enter/M/Enter
//   poster here <step_ms>         —— 在当前鼠标位置右键，然后同样按键
//   poster mouseloc               —— 只打印当前鼠标位置

let a = CommandLine.arguments
let src = CGEventSource(stateID: .hidSystemState)

func mouseLoc() -> CGPoint {
    CGEvent(source: nil)?.location ?? .zero
}
func wait(_ ms: Int) { usleep(UInt32(max(0, ms)) * 1000) }

func rightClick(_ p: CGPoint) {
    CGEvent(mouseEventSource: src, mouseType: .mouseMoved,
            mouseCursorPosition: p, mouseButton: .right)?.post(tap: .cghidEventTap)
    wait(120)
    CGEvent(mouseEventSource: src, mouseType: .rightMouseDown,
            mouseCursorPosition: p, mouseButton: .right)?.post(tap: .cghidEventTap)
    wait(80)
    CGEvent(mouseEventSource: src, mouseType: .rightMouseUp,
            mouseCursorPosition: p, mouseButton: .right)?.post(tap: .cghidEventTap)
}

func key(_ code: CGKeyCode) {
    CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
    wait(45)
    CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
}

guard a.count >= 2 else { print("参数不足"); exit(1) }

if a[1] == "mouseloc" {
    let p = mouseLoc()
    print("\(Int(p.x)) \(Int(p.y))")
    exit(0)
}

var point = CGPoint.zero
var step = 500
if a[1] == "at", a.count >= 5, let x = Double(a[2]), let y = Double(a[3]), let s = Int(a[4]) {
    point = CGPoint(x: x, y: y); step = s
} else if a[1] == "here", a.count >= 3, let s = Int(a[2]) {
    point = mouseLoc(); step = s
} else {
    print("用法: poster at x y step | here step | mouseloc"); exit(1)
}

print("右键坐标: \(Int(point.x)),\(Int(point.y))  按键间隔: \(step)ms")
rightClick(point)
wait(max(step, 800))            // 等菜单完全弹出（这是最关键的一段）

print("→ Q（定位 Quick Actions）")
key(12); wait(step)
print("→ K")
key(40); wait(step)
print("→ Enter（展开子菜单）")
key(36); wait(max(step, 700))
print("→ M（选 Markup）")
key(46); wait(step)
print("→ Enter（执行）")
key(36)
print("完成：已发送 右键 → Q → K → Enter → M → Enter")
SWIFT
  echo "==> 首次运行，正在编译事件工具…"
  swiftc "$SRC" -o "$POSTER" 2>&1 | grep -E "error:" && { echo "编译失败"; exit 1; }
fi

# ---------- 2. 定位点击位置 ----------
if [ "$MODE" = "here" ]; then
  echo "==> 使用当前鼠标位置（请先把鼠标悬停在测试图上）"
elif [ "$MODE" = "auto" ]; then
  echo "==> 定位测试图…"
  if [ ! -f "$FILE" ]; then
    echo "!! 找不到测试图：$FILE" >&2
    exit 1
  fi
  # 让 Finder 打开目录并选中该文件
  osascript -e "tell application \"Finder\"" \
            -e "activate" \
            -e "set f to POSIX file \"$FILE\" as alias" \
            -e "reveal f" \
            -e "end tell" >/dev/null 2>&1
  sleep 1.2
  # 用 AX 取内容列表的位置（列表视图下即文件所在区域）
  INFO=$(osascript <<'EOS' 2>/dev/null
tell application "System Events" to tell process "Finder"
  set fe to value of attribute "AXFocusedUIElement"
  set p to position of fe
  set s to size of fe
  return ((item 1 of p) as string) & " " & ((item 2 of p) as string) & " " & ((item 1 of s) as string)
end tell
EOS
)
  if [ -n "$INFO" ]; then
    X=$(echo "$INFO" | awk '{print $1}')
    Y=$(echo "$INFO" | awk '{print $2}')
    CLICK_X=$((X + 80))
    CLICK_Y=$((Y + 14))
    echo "    用 AX 列表位置推算：$CLICK_X,$CLICK_Y"
  else
    echo "    AX 定位失败，退回当前鼠标位置"
    MODE="here"
  fi
elif [ "$MODE" = "xy" ]; then
  echo "==> 使用指定坐标：$CLICK_X,$CLICK_Y"
fi

if [ ! -f "$FILE" ]; then
  echo "!! 找不到测试图：$FILE" >&2
  exit 1
fi

echo "    测试图：$FILE"
echo "    执行前 mtime：$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$FILE")  inode：$(stat -f '%i' "$FILE")"

if [ "$MODE" = "dry" ]; then
  echo "==> --dry：只定位，不发送任何事件。"
  exit 0
fi

# ---------- 3. 发送事件 ----------
echo
if [ "$MODE" = "here" ]; then
  "$POSTER" here "$STEP_MS"
else
  "$POSTER" at "$CLICK_X" "$CLICK_Y" "$STEP_MS"
fi

# ---------- 4. 结果自检 ----------
sleep 2
echo
echo "==> 执行后 mtime：$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$FILE")  inode：$(stat -f '%i' "$FILE")"
cat <<'EOF'

如果 Markup 窗口没弹出来，按这个顺序排查：
  1. 系统设置 ▸ 隐私与安全性 ▸ 辅助功能：把你当前用的终端勾上
  2. 不是列表视图：在 Finder 里按 ⌘2 切到列表视图，再跑一次
  3. 菜单反应慢：STEP_MS=800 bash scripts/markup_click.sh 再试
  4. 完全没反应：用 --here，把鼠标悬停在图片上再跑
EOF
