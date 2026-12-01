#!/bin/bash
# 不使用 Xcode，仅凭 Command Line Tools 构建 Option Click Saver。
# 用法：bash build_without_xcode.sh       （构建后自动打开 App）
#       NO_OPEN=1 bash build_without_xcode.sh   （只构建，不打开）
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx13.0"
OUT="$ROOT/dist"
APP="$OUT/OptionClickSaver.app"
APPEX="$APP/Contents/PlugIns/SafariExtension.appex"

# 显式指定 Command Line Tools，避免已安装 Xcode 但未接受许可时 xcrun 拦截。
SWIFTC="/Library/Developer/CommandLineTools/usr/bin/swiftc"
SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
if [ ! -x "$SWIFTC" ]; then
  SWIFTC="$(command -v swiftc || true)"
fi
if [ -z "$SWIFTC" ]; then
  echo "❌ 未找到 swiftc，请先安装 Xcode Command Line Tools：xcode-select --install"
  exit 1
fi
SDK_FLAGS=""
if [ -d "$SDK" ]; then
  SDK_FLAGS="-sdk $SDK"
fi

echo "==> 清理旧产物"
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" \
         "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"

echo "==> 编译容器 App（SwiftUI 设置界面）"
"$SWIFTC" $SDK_FLAGS -target "$TARGET" -O -o "$APP/Contents/MacOS/OptionClickSaver" \
  OptionClickSaver/AppSettings.swift \
  OptionClickSaver/OptionClickSaverApp.swift \
  OptionClickSaver/ContentView.swift

echo "==> 编译 Safari 原生扩展"
"$SWIFTC" $SDK_FLAGS -target "$TARGET" -O -o "$APPEX/Contents/MacOS/SafariExtension" \
  -Xlinker -e -Xlinker _NSExtensionMain \
  OptionClickSaver/AppSettings.swift \
  SafariExtension/SafariWebExtensionHandler.swift

# Xcode 会在编译时替换 Info.plist 里的 $(...) 变量；这里手工替换。
echo "==> 生成 Info.plist"
cp OptionClickSaver/Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleDevelopmentRegion  -string en                        "$APP/Contents/Info.plist"
plutil -replace CFBundleExecutable          -string OptionClickSaver          "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier          -string com.optionclicksaver.app  "$APP/Contents/Info.plist"
plutil -replace CFBundleName                -string OptionClickSaver          "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString  -string 1.0.0                     "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion             -string 1                         "$APP/Contents/Info.plist"
plutil -replace LSMinimumSystemVersion      -string 13.0                      "$APP/Contents/Info.plist"

cp SafariExtension/Info.plist "$APPEX/Contents/Info.plist"
plutil -replace CFBundleDevelopmentRegion  -string en                                  "$APPEX/Contents/Info.plist"
plutil -replace CFBundleExecutable          -string SafariExtension                     "$APPEX/Contents/Info.plist"
plutil -replace CFBundleIdentifier          -string com.optionclicksaver.app.extension  "$APPEX/Contents/Info.plist"
plutil -replace CFBundleName                -string SafariExtension                     "$APPEX/Contents/Info.plist"
plutil -replace CFBundleShortVersionString  -string 1.0.0                               "$APPEX/Contents/Info.plist"
plutil -replace CFBundleVersion             -string 1                                   "$APPEX/Contents/Info.plist"
plutil -replace LSMinimumSystemVersion      -string 13.0                                "$APPEX/Contents/Info.plist"
plutil -replace NSExtension.NSExtensionPrincipalClass -string SafariWebExtensionHandler   "$APPEX/Contents/Info.plist"

echo "==> 拷贝资源"
cp OptionClickSaver/AppIcon.icns "$APP/Contents/Resources/"
cp SafariExtension/Resources/*   "$APPEX/Contents/Resources/"

echo "==> ad-hoc 签名（等同于 Xcode 的 Sign to Run Locally）"
codesign --force --sign - --entitlements SafariExtension/SafariExtension.entitlements "$APPEX"
codesign --force --sign - --entitlements OptionClickSaver/OptionClickSaver.entitlements "$APP"

echo "==> 验证签名"
codesign --verify --verbose=2 "$APPEX"
codesign --verify --verbose=2 "$APP"

echo "✅ 构建完成：$APP"
if [ "${NO_OPEN:-0}" != "1" ]; then
  open "$APP"
fi

cat <<'EOF'

启用步骤（Safari 17+，本机 27 请用「设置」里的「开发者」标签，不是菜单栏）：
1. 先把 dist/OptionClickSaver.app 拖到“应用程序”文件夹并打开一次（让系统注册扩展）
2. Safari → 设置 → 高级 → 勾选“显示 Web 开发者功能”
3. Safari → 设置 → 开发者 → 勾选“允许未签名的扩展”（退出 Safari 会重置，每次重开都要重勾）
4. Safari → 设置 → 扩展 → 勾选 “Option Click Saver”
5. 点击工具栏扩展图标，在弹窗中选择保存位置；按住 Option 点击图片即可保存
EOF
