#!/usr/bin/env bash
# 编译 release 并组装成 build/FrameLoupe.app（本地 ad-hoc 签名，自用无需开发者证书）
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/FrameLoupe.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/FrameLoupe" "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/FrameLoupe.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"

echo "已生成 $APP"
