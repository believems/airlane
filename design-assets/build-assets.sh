#!/bin/bash
# AirLane 图标资产工厂：SVG 源 → 双端全套图标产物
# 用法：在 design-assets/ 目录下执行 ./build-assets.sh
# 产物：exports/（AppIcon.icns + AppIcon.ico + Windows 磁贴全套 + MANIFEST.md），
#       并同步替换 ../macos/AppIcon.icns（macOS 图标来源关系自此唯一）。
# 工具链：rsvg-convert（SVG→PNG）、iconutil（iconset→icns）、python3+Pillow（单色变体/ICO 拼装）。
# 产物文件名与 Windows Package.appxmanifest 引用及既有资产像素规格一一对应，可直接整套替换。
set -euo pipefail
cd "$(dirname "$0")"

SRC_MAIN=airlane-app-icon.svg
SRC_WIDE=airlane-wide-banner.svg
SRC_SPLASH=airlane-splash.svg
OUT=exports

die() { echo "❌ $*" >&2; exit 1; }

for cmd in rsvg-convert iconutil python3 shasum; do
  command -v "$cmd" >/dev/null 2>&1 || die "缺少工具：$cmd"
done
python3 -I -c "import PIL" 2>/dev/null || die "python3 缺少 Pillow"
for f in "$SRC_MAIN" "$SRC_WIDE" "$SRC_SPLASH"; do
  [ -f "$f" ] || die "缺少源文件：$f"
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/airlane-assets.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"

render() { # render <svg> <width> <height> <png>
  rsvg-convert -w "$2" -h "$3" "$1" -o "$4"
}

monochrome() { # monochrome <src.png> <dst.png> <RRGGBB>：保留形状 alpha，RGB 全替纯色
  python3 -I - "$1" "$2" "$3" <<'PYEOF'
import sys
from PIL import Image
src, dst, hexcolor = sys.argv[1], sys.argv[2], sys.argv[3]
r, g, b = int(hexcolor[0:2], 16), int(hexcolor[2:4], 16), int(hexcolor[4:6], 16)
im = Image.open(src).convert('RGBA')
alpha = im.split()[3]
solid = Image.new('RGBA', im.size, (r, g, b, 0))
solid.putalpha(alpha)
solid.save(dst)
PYEOF
}

pack_ico() { # pack_ico <out.ico> <frame.png>...：PNG-in-ICO 拼装（帧序对应 ICO_SIZES）
  python3 -I - "$@" <<'PYEOF'
import struct, sys
out, paths = sys.argv[1], sys.argv[2:]
sizes = [(16, 16), (20, 20), (24, 24), (32, 32), (48, 48), (64, 64), (96, 96), (128, 128), (256, 256)]
assert len(paths) == len(sizes), "ICO 帧数与尺寸表不一致"
blobs = [open(p, 'rb').read() for p in paths]
offset = 6 + 16 * len(blobs)
entries = b''
for (w, h), blob in zip(sizes, blobs):
    entries += struct.pack('<BBBBHHII', 0 if w >= 256 else w, 0 if h >= 256 else h,
                           0, 0, 1, 32, len(blob), offset)
    offset += len(blob)
with open(out, 'wb') as f:
    f.write(struct.pack('<HHH', 0, 1, len(blobs)) + entries + b''.join(blobs))
PYEOF
}

rm -rf "$OUT"
mkdir -p "$OUT"

# ---------- macOS icns（10 件套，同既有 icns 结构） ----------
while read -r name size; do
  render "$SRC_MAIN" "$size" "$size" "$ICONSET/$name"
done <<'EOF'
icon_16x16.png 16
icon_16x16@2x.png 32
icon_32x32.png 32
icon_32x32@2x.png 64
icon_128x128.png 128
icon_128x128@2x.png 256
icon_256x256.png 256
icon_256x256@2x.png 512
icon_512x512.png 512
icon_512x512@2x.png 1024
EOF
iconutil -c icns -o "$OUT/AppIcon.icns" "$ICONSET"

# ---------- Windows 磁贴（scale 各档，像素规格与既有资产对拍一致） ----------
emit_scale_series() { # <svg> <basename> <s100> <s125> <s150> <s200> <s400>
  local src=$1 base=$2
  render "$src" "$3" "$3" "$OUT/$base.png"
  render "$src" "$4" "$4" "$OUT/$base.scale-125.png"
  render "$src" "$5" "$5" "$OUT/$base.scale-150.png"
  render "$src" "$6" "$6" "$OUT/$base.scale-200.png"
  render "$src" "$7" "$7" "$OUT/$base.scale-400.png"
}
emit_scale_series "$SRC_MAIN" Square44x44Logo 44 55 66 88 176
emit_scale_series "$SRC_MAIN" Square71x71Logo 71 89 107 142 284
emit_scale_series "$SRC_MAIN" Square150x150Logo 150 188 225 300 600
emit_scale_series "$SRC_MAIN" Square310x310Logo 310 388 465 620 1240
emit_scale_series "$SRC_MAIN" StoreLogo 50 63 75 100 200

emit_wh_series() { # <svg> <basename> <"W H">×5
  local src=$1 base=$2
  render "$src" $3 "$OUT/$base.png"
  render "$src" $4 "$OUT/$base.scale-125.png"
  render "$src" $5 "$OUT/$base.scale-150.png"
  render "$src" $6 "$OUT/$base.scale-200.png"
  render "$src" $7 "$OUT/$base.scale-400.png"
}
emit_wh_series "$SRC_WIDE" Wide310x150Logo "310 150" "388 188" "465 225" "620 300" "1240 600"
emit_wh_series "$SRC_SPLASH" SplashScreen "620 300" "775 375" "930 450" "1240 600" "2480 1200"

# ---------- Windows targetsize（14 档×3 变体：彩色/单色白/单色品牌深蓝） ----------
for ts in 16 20 24 30 32 36 40 48 60 64 72 80 96 256; do
  color="$OUT/Square44x44Logo.targetsize-$ts.png"
  render "$SRC_MAIN" "$ts" "$ts" "$color"
  monochrome "$color" "$OUT/Square44x44Logo.targetsize-${ts}_altform-unplated.png" FFFFFF
  monochrome "$color" "$OUT/Square44x44Logo.targetsize-${ts}_altform-lightunplated.png" 1B3CA8
done

# ---------- Windows AppIcon.ico（九帧 PNG-in-ICO） ----------
ICO_SIZES="16 20 24 32 48 64 96 128 256"
frames=""
for s in $ICO_SIZES; do
  render "$SRC_MAIN" "$s" "$s" "$WORK/ico-$s.png"
  frames="$frames $WORK/ico-$s.png"
done
# shellcheck disable=SC2086
pack_ico "$OUT/AppIcon.ico" $frames

# ---------- 同步替换 macOS 图标 ----------
cp "$OUT/AppIcon.icns" ../macos/AppIcon.icns

# ---------- MANIFEST ----------
{
  echo "# AirLane 图标资产导出清单"
  echo
  echo "- 源：\`airlane-app-icon.svg\`（主源，1024 画布航空蓝纸飞机）；"
  echo "  \`airlane-wide-banner.svg\`（Wide 磁贴横幅衍生源）、\`airlane-splash.svg\`（启动屏衍生源）"
  echo "  ——三个文件共享同一纸飞机几何（path 数据一致）。"
  echo "- 生成命令：在 \`design-assets/\` 下执行 \`./build-assets.sh\`"
  echo "  （工具链：rsvg-convert + iconutil + python3/Pillow，均以本机路径调用）。"
  echo "- 产物消费：macOS 取 \`AppIcon.icns\`（脚本已同步替换 \`macos/AppIcon.icns\`，"
  echo "  \`Info.plist\` CFBundleIconFile=AppIcon.icns 引用关系不变）；Windows 域取其余全套"
  echo "  （文件名与 \`Package.appxmanifest\` 引用一致，像素规格与既有资产逐档对拍）。"
  echo "- 单色变体：\`_altform-unplated\` = 纯白（深色任务栏）；"
  echo "  \`_altform-lightunplated\` = 品牌深蓝 #1B3CA8（浅色任务栏）。"
  echo
  echo "## 产物 SHA-256"
  echo
  echo '```'
  (cd "$OUT" && shasum -a 256 AppIcon.icns AppIcon.ico *.png)
  echo '```'
} > "$OUT/MANIFEST.md"

count=$(ls "$OUT" | grep -c -v '^MANIFEST.md$')
echo "✅ 资产导出完成：$OUT/（$count 件产物 + MANIFEST.md）；../macos/AppIcon.icns 已同步替换"
