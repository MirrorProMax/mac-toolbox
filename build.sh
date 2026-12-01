#!/usr/bin/env bash
#
# 编译并打包统一的「Mac 工具箱」菜单栏 App（无需 Xcode）。
# 用法：
#   ./build.sh                    按本机 CPU 架构编译（最快）
#   ./build.sh --universal        编译 Universal 双架构（arm64 + x86_64）
#   SIGN_IDENTITY="..." ./build.sh   指定 Developer ID 签名
#
set -eo pipefail

ARCH_MODE="native"
for arg in "$@"; do
  case "$arg" in
    --universal) ARCH_MODE="universal" ;;
    -h|--help)
      echo "用法：./build.sh [--universal]"
      exit 0 ;;
    *) echo "未知参数：$arg" >&2; exit 1 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_SRC="$ROOT/App"
MOD="$ROOT/Modules"
BUILD="$ROOT/build"
APP_DIR="$BUILD/Mac 工具箱.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
EXEC="MacToolkit"

APP_NAME="Mac 工具箱"
BUNDLE_ID="com.example.mactoolkit.app"
VERSION="1.0.0"
BUILD_VERSION="1"
MIN_OS="13.0"
TARGET_ARCH="$(uname -m)"

# 需要编译的模块源码（不含各模块自己的 main.swift / AppDelegate.swift / StatusBarController.swift）
SOURCES=(
  "$APP_SRC/main.swift"
  "$APP_SRC/ToolkitAppDelegate.swift"
  "$APP_SRC/ToolboxFeature.swift"
  "$APP_SRC/ToolkitSettingsView.swift"
  "$APP_SRC/MenuBarController.swift"
  "$APP_SRC/DropCollectorPanel.swift"
  "$APP_SRC/FileFeature.swift"
  "$APP_SRC/PDFWidthAlignFeature.swift"
  "$APP_SRC/MediaAssistantService.swift"
  "$APP_SRC/ExitLockService.swift"
  # 窗口复位器
  "$MOD/WindowResetter/AboutView.swift"
  "$MOD/WindowResetter/AdaptiveCenterManager.swift"
  "$MOD/WindowResetter/Diag.swift"
  "$MOD/WindowResetter/LoginItemManager.swift"
  "$MOD/WindowResetter/Preferences.swift"
  "$MOD/WindowResetter/SettingsView.swift"
  "$MOD/WindowResetter/StageManagerDetector.swift"
  "$MOD/WindowResetter/WindowManager.swift"
  # 媒体助手
  "$MOD/MediaAssistant/Sources/MediaAssistant/AudioMonitor.swift"
  "$MOD/MediaAssistant/Sources/MediaAssistant/DDCController.swift"
  "$MOD/MediaAssistant/Sources/MediaAssistant/DebugLog.swift"
  "$MOD/MediaAssistant/Sources/MediaAssistant/DisplayAudioGate.swift"
  "$MOD/MediaAssistant/Sources/MediaAssistant/DisplayResolver.swift"
  "$MOD/MediaAssistant/Sources/MediaAssistant/HIDKeyMonitor.swift"
  "$MOD/MediaAssistant/Sources/MediaAssistant/KeyMonitor.swift"
  "$MOD/MediaAssistant/Sources/MediaAssistant/LevelKeyEngine.swift"
  "$MOD/MediaAssistant/Sources/MediaAssistant/NativeLevel.swift"
  "$MOD/MediaAssistant/Sources/MediaAssistant/OSDController.swift"
  # 退出锁
  "$MOD/MacExitLock/Sources/MacExitLock/BezelWindow.swift"
  "$MOD/MacExitLock/Sources/MacExitLock/DiagnosticLog.swift"
  "$MOD/MacExitLock/Sources/MacExitLock/EventMonitor.swift"
  "$MOD/MacExitLock/Sources/MacExitLock/HealthMonitor.swift"
  "$MOD/MacExitLock/Sources/MacExitLock/PreferencesWindow.swift"
  "$MOD/MacExitLock/Sources/MacExitLock/Settings.swift"
  "$MOD/MacExitLock/Sources/MacExitLock/Version.swift"
)

FRAMEWORKS=(
  -framework AppKit -framework SwiftUI -framework CoreGraphics
  -framework ApplicationServices -framework ServiceManagement
  -framework Foundation -framework IOKit -framework CoreAudio
  -framework AVFoundation -framework UniformTypeIdentifiers
)

mkdir -p "$BUILD"
compile_one() {
  local arch="$1" out="$2"
  echo "==> 编译 Swift（$arch，macOS $MIN_OS+）"
  swiftc -O -target "$arch-apple-macosx$MIN_OS" "${FRAMEWORKS[@]}" "${SOURCES[@]}" -o "$out"
}

if [ "$ARCH_MODE" = "universal" ]; then
  TMP="$BUILD/.universal"
  mkdir -p "$TMP"
  compile_one arm64 "$TMP/arm64"
  compile_one x86_64 "$TMP/x86_64"
  lipo -create -output "$BUILD/$EXEC" "$TMP/arm64" "$TMP/x86_64"
  echo "==> $(lipo -info "$BUILD/$EXEC")"
else
  compile_one "$TARGET_ARCH" "$BUILD/$EXEC"
fi

echo "==> 组装 .app 包"
rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$RESOURCES"
cp "$BUILD/$EXEC" "$MACOS/$EXEC"
chmod +x "$MACOS/$EXEC"

sed -e 's/$(EXECUTABLE_NAME)/'"$EXEC"'/g' \
    -e 's/$(PRODUCT_NAME)/'"$APP_NAME"'/g' \
    -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/'"$BUNDLE_ID"'/g' \
    -e 's/$(MARKETING_VERSION)/'"$VERSION"'/g' \
    -e 's/$(CURRENT_PROJECT_VERSION)/'"$BUILD_VERSION"'/g' \
    -e 's/$(MACOSX_DEPLOYMENT_TARGET)/'"$MIN_OS"'/g' \
    "$APP_SRC/Info.plist" > "$CONTENTS/Info.plist"

# 随 App 打包 PDF 对齐脚本
cp "$MOD/PDFWidthAligner/pdf_width_align.py" "$RESOURCES/pdf_width_align.py"

# 签名身份优先级：
#   1) SIGN_IDENTITY 环境变量显式指定（发布时用 Developer ID）
#   2) 钥匙串中的固定自签名证书（本地开发，保证 TCC 授权跨构建不失效）
#   3) 兜底 ad-hoc（每次构建换哈希，辅助功能授权会反复失效，仅临时使用）
LOCAL_SIGN_NAME="MacToolkit Local Signing"
if [ -n "${SIGN_IDENTITY:-}" ]; then
  echo "==> 签名（指定证书：$SIGN_IDENTITY；Hardened Runtime + 时间戳）"
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_DIR"
elif security find-identity -v -p codesigning "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null | grep -q "$LOCAL_SIGN_NAME" ||
     security find-certificate -a -c "$LOCAL_SIGN_NAME" "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1; then
  echo "==> 签名（固定自签名证书：$LOCAL_SIGN_NAME；TCC 授权跨构建稳定）"
  codesign --force --deep --sign "$LOCAL_SIGN_NAME" "$APP_DIR"
else
  echo "==> 签名（ad-hoc，注意：辅助功能授权会随每次构建失效）"
  echo "    运行 scripts/setup-signing.sh 生成本地固定证书可解决。"
  codesign --force --deep --sign - "$APP_DIR"
fi
echo "==> designated requirement:"
codesign -d -r- "$APP_DIR" 2>&1 | grep designated

# 安装到「应用程序」目录：让 App 像普通 macOS 应用一样出现在启动台/应用程序里。
# TCC 授权还绑定 App 路径，固定装到 /Applications 才不会因运行位置变化而再次失效。
# 先退出正在运行的旧实例（仅按 bundle id 精确匹配本 App），再替换，避免占用导致拷贝失败。
INSTALLED="/Applications/$APP_NAME.app"
if pgrep -f "$APP_NAME.app/Contents/MacOS/$EXEC" >/dev/null 2>&1; then
  echo "==> 退出正在运行的旧实例"
  pkill -f "$APP_NAME.app/Contents/MacOS/$EXEC" 2>/dev/null || true
  sleep 1
fi
echo "==> 安装到 /Applications：$INSTALLED"
rm -rf "$INSTALLED"
cp -R "$APP_DIR" "$INSTALLED"

echo "==> 完成：$INSTALLED"
echo "    首次运行后请到 系统设置 › 隐私与安全性 › 辅助功能 勾选「Mac 工具箱」。"
