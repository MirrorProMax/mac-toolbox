#!/usr/bin/env bash
#
# build.sh —— 编译 Mac退出锁 并打包成 .app
#
# 注意:本环境 Swift 6.3 + CommandLineTools 14 的 SPM manifest 链接器有 bug
#       (PackageDescription 符号 ld 找不到),所以直接用 swiftc 编译,
#       不走 Swift Package Manager。Package.swift 仍保留作开发约定参考。
#
# 用法:
#   ./build.sh           # 默认 release 模式,产物直接部署到 /Applications/Mac退出锁.app
#   ./build.sh debug     # debug 模式
#
set -euo pipefail

cd "$(dirname "$0")"

CONFIG="${1:-release}"
APP_NAME="Mac退出锁"
BIN_NAME="MacExitLock"
BUNDLE_ID="com.example.mactoolkit.macexitlock"
VERSION="2.0.2"

if [[ "$CONFIG" == "debug" ]]; then
  OPT_LEVEL="-Onone"
  OUT_DIR=".build/debug"
else
  OPT_LEVEL="-O"
  OUT_DIR=".build/release"
fi

mkdir -p "$OUT_DIR"
BIN_PATH="$OUT_DIR/$BIN_NAME"

echo "▶ 编译 ($CONFIG)..."
swiftc \
  -target arm64-apple-macos13.0 \
  $OPT_LEVEL \
  -framework AppKit \
  -framework ApplicationServices \
  -framework Carbon \
  -framework ServiceManagement \
  -o "$BIN_PATH" \
  Sources/MacExitLock/main.swift \
  Sources/MacExitLock/AppDelegate.swift \
  Sources/MacExitLock/EventMonitor.swift \
  Sources/MacExitLock/HealthMonitor.swift \
  Sources/MacExitLock/DiagnosticLog.swift \
  Sources/MacExitLock/Version.swift \
  Sources/MacExitLock/BezelWindow.swift \
  Sources/MacExitLock/Settings.swift \
  Sources/MacExitLock/PreferencesWindow.swift

if [[ ! -f "$BIN_PATH" ]]; then
  echo "❌ 编译失败:未生成 $BIN_PATH"
  exit 1
fi

# 打包到临时暂存区(不污染工作区/桌面),随后直接部署到 /Applications
STAGING="$(mktemp -d)/$APP_NAME.app"
APP_DIR="$STAGING"
echo "▶ 打包 $APP_NAME.app (暂存: $STAGING)..."
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/$APP_NAME"
chmod +x "$APP_DIR/Contents/MacOS/$APP_NAME"

cat > "$APP_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>10</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>© 2026 MacToolkit Contributors</string>
</dict>
</plist>
EOF

# 用稳定的自签证书签名:证书公钥作为 TCC 身份,重编不再令"输入监控"授权失效。
# 证书 MacExitLockSigning 已导入登录钥匙串;若缺失则回退 ad-hoc(并告警:重编需重授权)。
echo "▶ 证书签名 (MacExitLockSigning)..."
if codesign --force --sign "MacExitLockSigning" "$APP_DIR" 2>/tmp/cs_err; then
  echo "✅ 已用稳定证书签名(重编不再失效输入监控授权)"
else
  echo "⚠️ 证书签名失败: $(cat /tmp/cs_err | head -1),回退 ad-hoc 签名"
  codesign --force --sign - "$APP_DIR" 2>/dev/null || { echo "❌ 签名失败"; rm -rf "$(dirname "$APP_DIR")"; exit 1; }
fi
echo "▶ 校验签名..."
codesign --verify --verbose "$APP_DIR" 2>&1 | tail -2

# 直接部署到 /Applications(原子替换:先拷到临时名,再移除旧包并重命名;不污染工作区/桌面)
DEPLOY="/Applications/$APP_NAME.app"
echo "▶ 部署到 $DEPLOY ..."
if cp -R "$APP_DIR" "${DEPLOY}.tmp" 2>/dev/null; then
  rm -rf "$DEPLOY"
  mv "${DEPLOY}.tmp" "$DEPLOY"
  echo "✅ 已部署: $DEPLOY"
  rm -rf "$(dirname "$APP_DIR")"   # 清理暂存
else
  echo "❌ 无法写入 /Applications(权限不足)。可用副本留在: $APP_DIR"
  echo "   请将该 .app 手动拖入『应用程序』文件夹,或用 sudo 运行 build.sh"
fi

echo ""
echo "首次运行请:"
echo "  1. 启动 $DEPLOY"
echo "  2. 在弹出的「辅助功能」授权框中点击「打开系统设置」并勾选本 App"
echo "  3. 若未弹出引导框,CGEvent.tapCreate 会在失败时 log 提示,进入「系统设置 → 隐私与安全性 → 辅助功能」勾选本 App"
echo "  4. 退出后重新启动一次(权限在重启后才生效)"