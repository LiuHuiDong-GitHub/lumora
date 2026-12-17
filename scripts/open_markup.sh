#!/bin/bash
# 最小实验脚本：选中图片 → 右键 → Q → A → Enter → M → Enter，看是否用 Markup 打开了图。
#
# 用法：
#   bash scripts/open_markup.sh
#   bash scripts/open_markup.sh /path/to/图片.png
#
# 它做四件事：
#   1. 在 Finder 里打开图片所在目录，并【明确选中】那张图
#   2. 记录当前所有窗口 → 右键那张图 → 按 Q A Enter M Enter
#   3. 对比窗口列表，告诉你有沒有新窗口弹出（= Markup 打开了）
#   4. 打印图片的 mtime / size / inode / SHA256 前后对比（有没有被写回）
set -u

IMG="${1:-/tmp/markup_room/lumora_markup_test.png}"

if [ ! -f "$IMG" ]; then
  echo "!! 图片不存在：$IMG" >&2
  exit 1
fi
IMG_ABS="$(cd "$(dirname "$IMG")" && pwd)/$(basename "$IMG")"
DIR="$(dirname "$IMG_ABS")"
NAME="$(basename "$IMG_ABS")"

# ---------- 事件助手（首次运行自动编译，之后复用） ----------
HELPER=/tmp/lumora_evt_helper
if [ ! -x "$HELPER" ]; then
  echo "==> 首次运行：编译事件助手…"
  cat > /tmp/lumora_evt_helper.swift <<'SWIFT'
import CoreGraphics
import Foundation
// helper click <x> <y> [right|left] | helper key <code> | helper windows
let a = CommandLine.arguments
let src = CGEventSource(stateID: .hidSystemState)
guard a.count >= 2 else { exit(1) }
switch a[1] {
case "click":
    guard a.count >= 4, let x = Double(a[2]), let y = Double(a[3]) else { exit(1) }
    let right = (a.count > 4 && a[4] == "right")
    let btn: CGMouseButton = right ? .right : .left
    let pt = CGPoint(x: x, y: y)
    CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: btn)?.post(tap: .cghidEventTap)
    usleep(150_000)
    CGEvent(mouseEventSource: src, mouseType: right ? .rightMouseDown : .leftMouseDown, mouseCursorPosition: pt, mouseButton: btn)?.post(tap: .cghidEventTap)
    usleep(80_000)
    CGEvent(mouseEventSource: src, mouseType: right ? .rightMouseUp : .leftMouseUp, mouseCursorPosition: pt, mouseButton: btn)?.post(tap: .cghidEventTap)
case "move":
    guard a.count >= 4, let x = Double(a[2]), let y = Double(a[3]) else { exit(1) }
    let pt = CGPoint(x: x, y: y)
    CGWarpMouseCursorPosition(pt)
    CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
case "key":
    guard a.count >= 3, let code = UInt16(a[2]) else { exit(1) }
    CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: true)?.post(tap: .cghidEventTap)
    usleep(45_000)
    CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: false)?.post(tap: .cghidEventTap)
case "windows":
    let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    if let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] {
        for w in list {
            let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
            let name = w[kCGWindowName as String] as? String ?? ""
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
            let bx = Int(b["X"] ?? -1), by = Int(b["Y"] ?? -1)
            let bw = Int(b["Width"] ?? -1), bh = Int(b["Height"] ?? -1)
            print("\(owner)\t\(name)\t\(layer)\t\(bx),\(by),\(bw)x\(bh)")
        }
    }
default:
    exit(1)
}
SWIFT
  swiftc /tmp/lumora_evt_helper.swift -o "$HELPER" 2>/dev/null || {
    echo "!! 编译失败，请先装 Xcode 命令行工具：xcode-select --install" >&2
    exit 1
  }
fi

# macOS 虚拟键码（不是 ASCII）
keycode_of() {
  case "$1" in
    return|enter) echo 36 ;; right) echo 124 ;; left) echo 123 ;;
    down) echo 125 ;; up) echo 126 ;; space) echo 49 ;; esc|escape) echo 53 ;;
    a) echo 0 ;; b) echo 11 ;; c) echo 8 ;; d) echo 2 ;; e) echo 14 ;;
    f) echo 3 ;; g) echo 5 ;; h) echo 4 ;; i) echo 34 ;; j) echo 38 ;;
    k) echo 40 ;; l) echo 37 ;; m) echo 46 ;; n) echo 45 ;; o) echo 31 ;;
    p) echo 35 ;; q) echo 12 ;; r) echo 15 ;; s) echo 1 ;; t) echo 17 ;;
    u) echo 32 ;; v) echo 9 ;; w) echo 13 ;; x) echo 7 ;; y) echo 16 ;;
    z) echo 6 ;;
    *) echo "" ;;
  esac
}

snapshot_file() {
  stat -f "%Sm|%z|%i" -t "%Y-%m-%d %H:%M:%S" "$IMG_ABS" 2>/dev/null
  shasum -a 256 "$IMG_ABS" 2>/dev/null | awk '{print $1}'
}

echo "════════════════════════════════════════════"
echo " 目标图片：$IMG_ABS"
echo "════════════════════════════════════════════"

# ---------- 1) 选中图片 ----------
echo
echo "① 在 Finder 中打开目录并选中该图…"
osascript <<EOF 2>&1
tell application "Finder"
  activate
  open POSIX file "$DIR"
  delay 0.4
  set current view of front window to list view
  delay 0.3
  set selection to {POSIX file "$IMG_ABS" as alias}
  delay 0.2
  try
    return "   已选中：" & (name of item 1 of selection)
  on error
    return "   已发出选中指令（名字读不到，但选择已设置）"
  end try
end tell
EOF
sleep 1.0

# ---------- 2) 记录基线 ----------
BEFORE_STAT=$(stat -f "%Sm|%z|%i" -t "%Y-%m-%d %H:%M:%S" "$IMG_ABS")
BEFORE_SHA=$(shasum -a 256 "$IMG_ABS" | awk '{print $1}')
BEFORE_WINS=$("$HELPER" windows | sort)

echo
echo "② 基线"
echo "   mtime/size/inode = $BEFORE_STAT"
echo "   SHA256           = $BEFORE_SHA"

# ---------- 3) 右键：定位“选中行”（不是列标题！） ----------
POS=$(osascript <<'EOF' 2>/dev/null
tell application "System Events" to tell process "Finder"
  try
    set fe to value of attribute "AXFocusedUIElement"
    set rl to role of fe
    if rl is not "AXOutline" and rl is not "AXList" and rl is not "AXTable" then return ""
    -- 读子元素，只认「被选中」的那一行（AXSelected = true）
    set kids to value of attribute "AXChildren" of fe
    repeat with k in kids
      try
        if (role of k) is "AXRow" then
          if (value of attribute "AXSelected" of k) is true then
            set p to position of k
            set s to size of k
            set cx to ((item 1 of p) + 80) as integer
            set cy to ((item 2 of p) + ((item 2 of s) / 2)) as integer
            return (cx as string) & " " & (cy as string)
          end if
        end if
      end try
    end repeat
    -- 拿不到选中行：退化为「列表顶部 + 表头 + 半个行高」，避开列标题
    set p to position of fe
    set s to size of fe
    return (((item 1 of p) + 80) as integer as string) & " " & (((item 2 of p) + 38) as integer as string)
  on error
    return ""
  end try
end tell
EOF
)
if [ -z "$POS" ]; then
  POS=$(osascript -e 'tell application "System Events" to get position of mouse' 2>/dev/null | tr -d ' ' | sed 's/,/ /')
  echo
  echo "③ 算不出文件行坐标，改用当前鼠标位置：$POS（请把鼠标停在图上再跑）"
else
  echo
  echo "③ 右键选中项：$POS"
fi
CX=$(echo "$POS" | awk '{print $1}')
CY=$(echo "$POS" | awk '{print $2}')
if [ -z "$CX" ] || [ -z "$CY" ]; then echo "!! 取不到坐标" >&2; exit 1; fi

# 先把鼠标挪到图片所在行上（看得见），停一下再右键
"$HELPER" move "$CX" "$CY"
sleep 0.4
"$HELPER" click "$CX" "$CY" right
sleep 1.2

# ---------- 4) 按键 ----------
echo
echo "④ 按键序列：Q → A → Enter → M → Enter"
for k in q a return m return; do
  CODE=$(keycode_of "$k")
  "$HELPER" key "$CODE"
  sleep 0.5
  echo "   · 已按 $k (键码 $CODE)"
done
sleep 2.5

# ---------- 5) 判断有没有打开 Markup ----------
AFTER_WINS=$("$HELPER" windows | sort)
NEW_WINS=$(comm -13 <(echo "$BEFORE_WINS") <(echo "$AFTER_WINS"))

echo
echo "⑤ 窗口对比"
if [ -z "$NEW_WINS" ]; then
  echo "   ❌ 没有新窗口出现 → Markup 没打开（按键没被菜单接受 / 菜单项定位不对）"
else
  echo "   新出现的窗口："
  echo "$NEW_WINS" | awk -F'\t' '{printf "     owner=%-20s name=%-20s rect=%s\n", $1, $2, $4}'
  if echo "$NEW_WINS" | grep -qiE "quicklook|qlmanage|markup"; then
    echo "   ✅ 属于 Quick Look / Markup → 图片是用 Markup 打开的"
  else
    echo "   ⚠️ 新窗口不属于 Quick Look，可能是打开了别的（比如 Finder 菜单残留）"
  fi
fi

# ---------- 6) 文件是否被写回 ----------
AFTER_STAT=$(stat -f "%Sm|%z|%i" -t "%Y-%m-%d %H:%M:%S" "$IMG_ABS")
AFTER_SHA=$(shasum -a 256 "$IMG_ABS" | awk '{print $1}')

echo
echo "⑥ 文件状态"
echo "   之前 = $BEFORE_STAT"
echo "   现在 = $AFTER_STAT"
if [ "$BEFORE_STAT" = "$AFTER_STAT" ] && [ "$BEFORE_SHA" = "$AFTER_SHA" ]; then
  echo "   → 还没有变化（正常：你还没在 iPad 上画）"
else
  echo "   → 已经变化，SHA 前 12 位 $BEFORE_SHA → $AFTER_SHA"
fi

echo
echo "════════════════════════════════════════════"
echo " 接下来请在 Markup 窗口里画一个符号，然后回来说一声"
echo " 我可以随时复查，你也可以自己跑："
echo "   stat -f 'mtime=%Sm size=%z inode=%i' '$IMG_ABS'"
echo "════════════════════════════════════════════"
