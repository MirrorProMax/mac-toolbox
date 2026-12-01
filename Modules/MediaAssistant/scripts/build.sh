#!/bin/bash
# 媒体助手 · Swift 原生版构建脚本
# 编译 SwiftPM 包并打包成 .app；私有 OSD.framework 通过 -Xswiftc 注入。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# 优先用 CommandLineTools，避开 Xcode.app 未同意 license 导致 swiftc 卡在交互提示。
# 若调用方已显式设置 DEVELOPER_DIR 则尊重之。
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "/Library/Developer/CommandLineTools" ]; then
  export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi

CONFIG="${1:-release}"
APP="$ROOT/build/媒体助手.app"
BIN_DIR="$(swift build --disable-sandbox -c "$CONFIG" --show-bin-path)"

echo "==> 编译 ($CONFIG)..."
swift build --disable-sandbox -c "$CONFIG" \
  -Xswiftc -F"$ROOT/Sources/MediaAssistant" \
  -Xswiftc -F/System/Library/PrivateFrameworks \
  -Xswiftc -framework -Xswiftc OSD \
  -Xswiftc -import-objc-header -Xswiftc "$ROOT/Sources/MediaAssistant/Bridging-Header.h"

echo "==> 打包 .app: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MediaAssistant" "$APP/Contents/MacOS/MediaAssistant"
chmod +x "$APP/Contents/MacOS/MediaAssistant"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>MediaAssistant</string>
  <key>CFBundleIdentifier</key><string>com.example.mactoolkit.mediaassistant</string>
  <key>CFBundleName</key><string>媒体助手</string>
  <key>CFBundleDisplayName</key><string>媒体助手</string>
  <key>CFBundleVersion</key><string>1.0.0</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

echo "==> 完成：$APP"
echo "    可执行文件：$APP/Contents/MacOS/MediaAssistant"
