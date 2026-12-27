#!/usr/bin/env bash
# 重新绘制图标并生成 Support/FrameLoupe.icns（改了 render-icon.swift 之后运行）
set -euo pipefail
cd "$(dirname "$0")/.."

swift scripts/render-icon.swift Support/Icon/icon-1024.png
ICONSET="$(mktemp -d)/FrameLoupe.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z "$s" "$s" Support/Icon/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) Support/Icon/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o Support/FrameLoupe.icns
echo "已生成 Support/FrameLoupe.icns"
