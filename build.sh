#!/usr/bin/env bash
#
# 编译并打包统一的「Mac 工具箱」菜单栏 App（无需 Xcode）。
# 模块化构建：从 Modules/*/manifest.json 自动发现并组装模块。
#
# 用法：
#   ./build.sh                           打包全部模块（本机架构）
#   ./build.sh --modules 01,02,05        只打包指定编号的模块
#   ./build.sh --modules all --universal 全部模块 + Universal 双架构
#   SIGN_IDENTITY="..." ./build.sh        指定 Developer ID 签名
#
set -eo pipefail

ARCH_MODE="native"
MODULES_ARG="all"
while [ $# -gt 0 ]; do
  case "$1" in
    --universal) ARCH_MODE="universal"; shift ;;
    --modules)
      MODULES_ARG="${2:?--modules 后需给出模块编号，如 01,02 或 all}"
      shift 2
      ;;
    --modules=*) MODULES_ARG="${1#--modules=}"; shift ;;
    -h|--help)
      sed -n '2,12p' "$0"
      exit 0 ;;
    *) echo "未知参数：$1" >&2; exit 1 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_SRC="$ROOT/App"
MOD="$ROOT/Modules"
BUILD="$ROOT/build"
GEN="$BUILD/.generated"
APP_DIR="$BUILD/Mac 工具箱.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
EXEC="MacToolkit"

APP_NAME="Mac 工具箱"
BUNDLE_ID="com.example.mactoolkit.app"
VERSION="1.0.0"
BUILD_VERSION="1"
MIN_OS="14.0"
TARGET_ARCH="$(uname -m)"

echo "==> 解析模块清单（$MODULES_ARG）"
python3 "$ROOT/scripts/gen_modules.py" \
  --modules "$MODULES_ARG" --out "$GEN" --root "$ROOT"

# App 宿主源码（固定）+ 生成注册表 + 各模块源码（来自清单）
SOURCES=(
  "$APP_SRC/main.swift"
  "$APP_SRC/ToolkitAppDelegate.swift"
  "$APP_SRC/ToolkitModule.swift"
  "$APP_SRC/StatusItemManager.swift"
  "$GEN/GeneratedModules.swift"
  "$APP_SRC/MenuBarController.swift"
  "$APP_SRC/DropCollectorPanel.swift"
  "$APP_SRC/FileFeature.swift"
  "$APP_SRC/LoginItemManager.swift"
  "$APP_SRC/ToolkitSettingsView.swift"
  "$APP_SRC/ToolkitGeneralSettingsView.swift"
)
while IFS= read -r line; do
  [ -n "$line" ] && SOURCES+=("$line")
done < "$GEN/sources.txt"

FRAMEWORKS=(
  -framework AppKit -framework SwiftUI -framework CoreGraphics
  -framework ApplicationServices -framework ServiceManagement
  -framework Foundation -framework IOKit -framework CoreAudio
  -framework AVFoundation -framework UniformTypeIdentifiers
)

mkdir -p "$BUILD"
compile_one() {
  local arch="$1" out="$2"
  echo "==> 编译 Swift（$arch，macOS $MIN_OS+，${#SOURCES[@]} 个源文件）"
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

# 拷贝各模块声明的资源
while IFS=$'\t' read -r src name; do
  [ -n "$src" ] && cp "$src" "$RESOURCES/$name"
done < "$GEN/resources.tsv"

# 签名身份优先级：指定证书 > 固定自签名证书 > ad-hoc
LOCAL_SIGN_NAME="MacToolkit Local Signing"
if [ -n "${SIGN_IDENTITY:-}" ]; then
  echo "==> 签名（指定证书：$SIGN_IDENTITY）"
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_DIR"
elif security find-certificate -a -c "$LOCAL_SIGN_NAME" "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1; then
  echo "==> 签名（固定自签名证书；TCC 授权跨构建稳定）"
  codesign --force --deep --sign "$LOCAL_SIGN_NAME" "$APP_DIR"
else
  echo "==> 签名（ad-hoc；辅助功能授权会随每次构建失效，建议运行 scripts/setup-signing.sh）"
  codesign --force --deep --sign - "$APP_DIR"
fi
echo "==> designated requirement:"
codesign -d -r- "$APP_DIR" 2>&1 | grep designated

# 安装到「应用程序」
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
echo "    本次模块：$MODULES_ARG"
