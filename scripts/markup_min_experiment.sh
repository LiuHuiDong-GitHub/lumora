#!/bin/bash
# 「Quick Actions ▸ Markup」最小实验
#   1. 生成一张测试图（米色纸 + 几笔假笔迹，模拟 Lumora 手稿画布）
#   2. 记录基线：mtime / 大小 / inode / SHA256
#   3. Finder 里右键这张图 → 键入 Q K → Enter → 键入 M → Enter，打开 Markup
#   4. 后台盯住文件，一有变化就记录（mtime / inode / SHA 三项分别判断）
#
# 按键路径来自实测：右键 → Q K 定位到 Quick Actions → Enter 展开 → M 选中 Markup → Enter
set -u

ROOM="${ROOM:-/tmp/markup_room}"
IMG="$ROOM/lumora_markup_test.png"
BASELINE="/tmp/markup_baseline.txt"
WATCHLOG="/tmp/markup_watch.log"
POLL_INTERVAL=0.5

mkdir -p "$ROOM"

# ---------- 1) 生成测试图 ----------
make_test_image() {
  python3 - "$IMG" <<'PY'
import sys, zlib, struct, math
path = sys.argv[1]
W, H = 900, 1200
BG, INK, GUIDE = (250, 246, 235), (60, 54, 48), (205, 198, 186)
px = bytearray()
for y in range(H):
    px.append(0)
    for x in range(W):
        r, g, b = BG
        if x < 2 or y < 2 or x >= W - 2 or y >= H - 2:
            r, g, b = GUIDE
        if y == H // 2 and 40 < x < W - 40:
            r, g, b = GUIDE
        px.extend((r, g, b))

def set_px(x, y, color):
    if 0 <= x < W and 0 <= y < H:
        i = y * (W * 3 + 1) + 1 + x * 3
        px[i], px[i+1], px[i+2] = color

def stroke(points, width=7):
    radius = max(1, width // 2)
    for (x0, y0), (x1, y1) in zip(points, points[1:]):
        steps = max(2, int(max(abs(x1-x0), abs(y1-y0))))
        for s in range(steps + 1):
            t = s / steps
            x, y = int(x0 + (x1-x0)*t), int(y0 + (y1-y0)*t)
            for dy in range(-radius, radius+1):
                for dx in range(-radius, radius+1):
                    if dx*dx + dy*dy <= radius*radius:
                        set_px(x+dx, y+dy, INK)

for base in (260, 520, 780):
    pts = [(90 + i, base + int(38 * math.sin(i / 90.0))) for i in range(0, 720, 12)]
    stroke(pts)

raw = bytes(px)
def chunk(tag, data):
    return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff)
png = (b'\x89PNG\r\n\x1a\n'
       + chunk(b'IHDR', struct.pack('>IIBBBBB', W, H, 8, 2, 0, 0, 0))
       + chunk(b'IDAT', zlib.compress(raw, 9))
       + chunk(b'IEND', b''))
open(path, 'wb').write(png)
print(f"  测试图：{W}x{H}，{len(png)} 字节")
PY
}

snapshot() {  # mtime|size|inode|sha
  local st sha
  st=$(stat -f "%Sm|%z|%i" -t "%Y-%m-%d %H:%M:%S" "$IMG" 2>/dev/null)
  sha=$(shasum -a 256 "$IMG" 2>/dev/null | awk '{print $1}')
  echo "$st|$sha"
}

echo "==> 1) 生成测试图"
make_test_image

echo "==> 2) 记录基线"
BASE="$(snapshot)"
echo "$BASE" > "$BASELINE"
echo "    mtime | size | inode | sha"
echo "    $(echo "$BASE" | tr '|' '\n' | head -4 | tr '\n' ' ')"

echo "==> 3) Finder 里定位并右键"
osascript <<OSA >/dev/null 2>&1
tell application "Finder"
  activate
  close every window
  open POSIX file "$ROOM"
end tell
delay 1.2
tell application "Finder"
  set current view of front window to list view
  reveal POSIX file "$IMG"
end tell
delay 1.2
OSA

# 列表区域坐标（焦点元素就是内容列表；失败则退回窗口左下角）
GEOM=$(osascript <<'OSA' 2>/dev/null
tell application "System Events" to tell process "Finder"
  try
    set fe to value of attribute "AXFocusedUIElement"
    if (role of fe) is "AXList" then
      set p to position of fe
      set s to size of fe
      return ((item 1 of p) as string) & " " & ((item 2 of p) as string)
    end if
  end try
  return "0 0"
end tell
OSA
)
read -r LX LY <<< "$GEOM"
if [ "${LX:-0}" -eq 0 ]; then
  echo "    !! 拿不到列表坐标，右键可能点不中" >&2
fi
CX=$((LX + 60)); CY=$((LY + 16))
echo "    右键点：($CX, $CY)"
/tmp/rc "$CX" "$CY" right
sleep 0.8

echo "==> 4) 键入 Q K → Enter → M → Enter"
osascript <<'OSA' 2>&1 | head -3
tell application "System Events"
  keystroke "q"
  delay 0.05
  keystroke "k"
  delay 0.45
  key code 36
  delay 0.55
  keystroke "m"
  delay 0.35
  key code 36
  return "按键序列已发送"
end tell
OSA

sleep 2.5
echo "==> 5) 确认窗口"
if [ -x /tmp/wins ]; then /tmp/wins | grep -iE "quicklook|qlmanage|markup" | head -3 || echo "    （没检测到 Markup 窗口，可能需要在界面上手动确认）"; fi

echo "==> 6) 后台开始盯文件"
: > "$WATCHLOG"
(
  BASE_SHA=$(echo "$BASE" | awk -F'|' '{print $4}')
  BASE_INODE=$(echo "$BASE" | awk -F'|' '{print $3}')
  BASE_MTIME=$(echo "$BASE" | awk -F'|' '{print $1}')
  start=$(date +%s)
  echo "$(date '+%H:%M:%S') 开始监听（基线 mtime=$BASE_MTIME inode=$BASE_INODE sha=${BASE_SHA:0:12}）" >> "$WATCHLOG"
  while :; do
    sleep "$POLL_INTERVAL"
    NOW=$(snapshot)
    N_MTIME=$(echo "$NOW" | awk -F'|' '{print $1}')
    N_SIZE=$(echo "$NOW" | awk -F'|' '{print $2}')
    N_INODE=$(echo "$NOW" | awk -F'|' '{print $3}')
    N_SHA=$(echo "$NOW" | awk -F'|' '{print $4}')
    if [ "$N_SHA" != "$BASE_SHA" ] || [ "$N_MTIME" != "$BASE_MTIME" ] || [ "$N_INODE" != "$BASE_INODE" ]; then
      echo "$(date '+%H:%M:%S') ★ 变化！mtime=$N_MTIME size=$N_SIZE inode=$N_INODE sha=${N_SHA:0:12}" >> "$WATCHLOG"
      [ "$N_SHA" != "$BASE_SHA" ] && echo "   → SHA 变了：内容真的被改写 ✅" >> "$WATCHLOG"
      [ "$N_SHA" = "$BASE_SHA" ] && echo "   → SHA 未变：只是被 touch（假阳性）" >> "$WATCHLOG"
      [ "$N_INODE" != "$BASE_INODE" ] && echo "   → inode 变了：原子保存，盯 fd 会漏，必须用 NSFilePresenter" >> "$WATCHLOG"
      cp "$IMG" "$ROOM/annotated_result.png" 2>/dev/null
      echo "   → 结果另存：$ROOM/annotated_result.png" >> "$WATCHLOG"
      break
    fi
    elapsed=$(( $(date +%s) - start ))
    [ $((elapsed % 60)) -eq 0 ] && echo "$(date '+%H:%M:%S') …已盯 ${elapsed}s" >> "$WATCHLOG"
    [ "$elapsed" -gt 1800 ] && echo "$(date '+%H:%M:%S') 超时结束" >> "$WATCHLOG" && break
  done
) &
echo "    （监听进程已挂后台，日志：$WATCHLOG）"

cat <<EOF

================ 实验已就绪 ================
测试图：$IMG

接下来请在 iPad 上：
  1. Quick Look / Markup 窗口里点「Annotate on iOS Device ▸ 你的 iPad」
  2. 在图上画一个符号
  3. 点「完成」
  4. 关掉窗口

我在盯 $IMG 的 mtime / inode / SHA，一有变化就记录。
画好后回我一句「画好了」。
==========================================
EOF
