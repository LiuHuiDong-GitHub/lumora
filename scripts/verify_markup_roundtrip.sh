#!/bin/bash
# 验证「Preview + Annotate on iOS Device 会不会把标注写回文件」。
#
# 这是整个「在 iPad 上标注当前画布」方案的命门：如果 Preview 标注完不写回文件，
# 方案就不成立（只能退回 Add Sketch 空画布）。本脚本给出一张「像 Lumora 手稿画布」
# 的测试图（米色纸 + 假笔迹），用 Preview 打开，然后盯住文件：
#   · 修改时间变了吗？
#   · 内容 SHA256 变了吗？
#   · inode 变了吗？（原子保存会换 inode，这是盯文件描述符最容易翻车的地方）
#
# 用法：
#   bash scripts/verify_markup_roundtrip.sh            # 生成测试图 + 打开 + 盯 15 分钟
#   bash scripts/verify_markup_roundtrip.sh --watch    # 只盯已有的测试图
#   bash scripts/verify_markup_roundtrip.sh --no-open  # 生成但不自动打开 Preview
#
# 测试图位置：~/Library/Caches/Lumora/MarkupTest/lumora_markup_test.png
set -u

WORK_DIR="$HOME/Library/Caches/Lumora/MarkupTest"
IMG="$WORK_DIR/lumora_markup_test.png"
RESULT="$WORK_DIR/annotated_result.png"
LOG="$WORK_DIR/watch.log"
TIMEOUT_SECONDS=900      # 15 分钟
POLL_INTERVAL=1

mkdir -p "$WORK_DIR"

# ---------- 生成测试图：米色纸 + 几笔假笔迹（模拟 Lumora 手稿画布） ----------
make_test_image() {
  python3 - "$IMG" <<'PY'
import sys, zlib, struct, math

path = sys.argv[1]
W, H = 900, 1200

# 米色纸（与 CanvasPaper.paper 一致：#FAF6EB）
BG = (250, 246, 235)
# 墨色（与 CanvasPaper.paper 的 inkColor 接近：（60,54,48））
INK = (60, 54, 48)
# 一条淡淡的参考线，方便肉眼确认标注画在了图上
GUIDE = (205, 198, 186)

px = bytearray()
for y in range(H):
    px.append(0)  # PNG 行过滤：0 = None
    for x in range(W):
        r, g, b = BG
        # 四周细边框
        if x < 2 or y < 2 or x >= W - 2 or y >= H - 2:
            r, g, b = GUIDE
        # 中间一条水平参考线
        if abs(y - H // 2) == 0 and 40 < x < W - 40:
            r, g, b = GUIDE
        px.extend((r, g, b))

def set_px(x, y, color):
    if not (0 <= x < W and 0 <= y < H):
        return
    i = y * (W * 3 + 1) + 1 + x * 3
    px[i], px[i+1], px[i+2] = color

def stroke(points, width=6):
    radius = max(1, width // 2)
    for (x0, y0), (x1, y1) in zip(points, points[1:]):
        steps = max(2, int(max(abs(x1-x0), abs(y1-y0))))
        for s in range(steps + 1):
            t = s / steps
            x = int(x0 + (x1 - x0) * t)
            y = int(y0 + (y1 - y0) * t)
            for dy in range(-radius, radius + 1):
                for dx in range(-radius, radius + 1):
                    if dx * dx + dy * dy <= radius * radius:
                        set_px(x + dx, y + dy, INK)

# 三笔「手写」波浪线，模拟已有笔迹
for base in (260, 520, 780):
    pts = []
    for i in range(0, 720, 12):
        x = 90 + i
        y = base + int(38 * math.sin(i / 90.0))
        pts.append((x, y))
    stroke(pts, width=7)

raw = bytes(px)

def chunk(tag, data):
    return (struct.pack('>I', len(data)) + tag + data
            + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff))

png = (b'\x89PNG\r\n\x1a\n'
       + chunk(b'IHDR', struct.pack('>IIBBBBB', W, H, 8, 2, 0, 0, 0))
       + chunk(b'IDAT', zlib.compress(raw, 9))
       + chunk(b'IEND', b''))
open(path, 'wb').write(png)
print(f"  测试图已生成：{W}x{H}，{len(png)} 字节")
PY
}

stat_line() {
  # 修改时间 / 大小 / inode
  stat -f "mtime=%Sm size=%z inode=%i" -t "%Y-%m-%d %H:%M:%S" "$IMG" 2>/dev/null
}

sha_of() {
  shasum -a 256 "$IMG" 2>/dev/null | awk '{print $1}'
}

MODE="${1:-}"

if [ "$MODE" != "--watch" ]; then
  echo "==> 生成测试图"
  make_test_image
fi

if [ ! -f "$IMG" ]; then
  echo "!! 找不到测试图：$IMG" >&2
  exit 1
fi

BEFORE_STAT="$(stat_line)"
BEFORE_SHA="$(sha_of)"

cat <<EOF

================ Lumora · Markup 回写验证 ================
测试图：$IMG
初始状态：$BEFORE_STAT
初始 SHA：$BEFORE_SHA

接下来请手动做这几步（只有 4 步）：

  1. Preview 里点右上角「标记」（铅笔圆圈图标）
  2. 点「Annotate on iOS Device ▸ 你的 iPad」
  3. iPad 上在这张图上随便画一笔，点「完成」
  4. 关掉 Preview 窗口（⌘W）

我在下面盯着文件，最长 $((TIMEOUT_SECONDS / 60)) 分钟。
EOF

if [ "$MODE" != "--no-open" ]; then
  open -a Preview "$IMG"
  echo "  （已用 Preview 打开）"
fi
echo

ELAPSED=0
CHANGED=0
while [ "$ELAPSED" -lt "$TIMEOUT_SECONDS" ]; do
  sleep "$POLL_INTERVAL"
  ELAPSED=$((ELAPSED + POLL_INTERVAL))

  NOW_STAT="$(stat_line)"
  NOW_SHA="$(sha_of)"

  if [ "$NOW_SHA" != "$BEFORE_SHA" ] || [ "$NOW_STAT" != "$BEFORE_STAT" ]; then
    echo
    echo "==> 文件变化了！（第 ${ELAPSED}s）"
    echo "    之前：$BEFORE_STAT"
    echo "    现在：$NOW_STAT"
    if [ "$NOW_SHA" = "$BEFORE_SHA" ]; then
      echo "    SHA 相同 → 只是 touched，内容没变（属于假阳性，方案里要滤掉）"
    else
      echo "    SHA 变了 → 内容真的被改写 ✅"
    fi
    before_inode="$(echo "$BEFORE_STAT" | sed -n 's/.*inode=\([0-9]*\).*/\1/p')"
    now_inode="$(echo "$NOW_STAT" | sed -n 's/.*inode=\([0-9]*\).*/\1/p')"
    if [ "$before_inode" != "$now_inode" ]; then
      echo "    inode 变了（$before_inode → $now_inode）→ 原子保存！盯 fd 会漏，必须用 NSFilePresenter"
    else
      echo "    inode 未变（$now_inode）→ 就地写入，fswatch/DispatchSource 也能收到"
    fi
    cp "$IMG" "$RESULT"
    echo "    已把结果另存：$RESULT"
    CHANGED=1
    break
  fi

  # 每 30 秒报一次心跳，让人知道还在盯
  if [ $((ELAPSED % 30)) -eq 0 ]; then
    echo "  …已盯 ${ELAPSED}s（当前 SHA 前 12 位：${NOW_SHA:0:12}）"
  fi
done

echo
if [ "$CHANGED" -eq 1 ]; then
  echo "================ 结论：✅ 方案成立 ================"
  echo "Preview 的标注写回了文件。可以用「mtime + SHA256 + NSFilePresenter」"
  echo "这条链路把手稿画布送到 iPad、再收回来。"
else
  echo "================ 结论：❌ 15 分钟内文件没变化 ================"
  echo "可能原因："
  echo "  · iPad 那步没走完（没点「完成」）"
  echo "  · Preview 只是把标注留在内存里，关窗口时才保存（那就再关一次窗口看看）"
  echo "  · 这张 Mac 上的 Preview 版本不支持 Annotate on iOS Device"
  echo "退路：改用 Continuity Sketch（编辑 ▸ 从 iPhone 或 iPad 添加 ▸ Add Sketch），"
  echo "      缺点是 iPad 上是空画布、没有底图。"
fi
echo "======================================================"
EOF
