#!/bin/bash
# 构建 Option Click Saver（需要完整安装 Xcode）。
set -euo pipefail

cd "$(dirname "$0")"

if ! command -v xcodebuild >/dev/null 2>&1 || ! xcodebuild -version 2>&1 | grep -q '^Xcode'; then
  echo "❌ 未找到完整的 Xcode（当前只有 Command Line Tools）。"
  echo "   请从 App Store 安装 Xcode，然后重新运行：bash build.sh"
  exit 1
fi

echo "==> 构建 OptionClickSaver（本地签名）"
xcodebuild \
  -project OptionClickSaver.xcodeproj \
  -scheme OptionClickSaver \
  -configuration Release \
  -derivedDataPath .build \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGN_STYLE=Manual \
  build

APP="$(pwd)/.build/Build/Products/Release/OptionClickSaver.app"
echo "==> 构建完成：$APP"
echo "==> 正在打开 App（如需放到应用程序文件夹，可自行拖入）"
open "$APP"

cat <<'EOF'

后续步骤：
1. 把 App 拖到“应用程序”并打开一次，让系统注册扩展。
2. Safari → 设置 → 高级 → 勾选“显示 Web 开发者功能”。
3. Safari → 设置 → 开发者 → 勾选“允许未签名的扩展”（退出 Safari 会重置）。
4. Safari → 设置 → 扩展：勾选 “Option Click Saver”。
5. 点击 Safari 工具栏的扩展图标，在弹窗中选择默认保存位置（下载文件夹 / 照片 App）。
6. 在网页中按住 Option 点击图片即可保存。容器 App 只用于提醒启用。
EOF
