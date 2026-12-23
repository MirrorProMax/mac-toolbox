#!/usr/bin/env bash
#
# 编译并打包统一的「Mac 工具箱」菜单栏 App（无需 Xcode）。
# 模块化构建：从 Modules/*/manifest.json 自动发现并组装模块。
#
# 用法：
#   ./build.sh                           打包全部模块（本机架构），装完自动启动
#   ./build.sh --modules 01,02,05        只打包指定编号的模块
#   ./build.sh --no-launch               只构建安装，不自动启动
#   ./build.sh --modules all --universal 全部模块 + Universal 双架构
#   SIGN_IDENTITY="..." ./build.sh        指定 Developer ID 签名
#
set -eo pipefail

ARCH_MODE="native"
MODULES_ARG="all"
NO_LAUNCH=0
while [ $# -gt 0 ]; do
  case "$1" in
    --universal) ARCH_MODE="universal"; shift ;;
    --no-launch) NO_LAUNCH=1; shift ;;
    --modules)
      MODULES_ARG="${2:?--modules 后需给出模块编号，如 01,02 或 all}"
      shift 2
      ;;
    --modules=*) MODULES_ARG="${1#--modules=}"; shift ;;
    -h|--help)
      sed -n '2,13p' "$0"
      exit 0 ;;
    *) echo "未知参数：$1" >&2; exit 1 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 启用仓库自带的 git 钩子：提交前拒绝「改了源码却没构建」的提交。
# 每次构建顺带幂等设置一次，clone 下来直接可用，不依赖人的记忆。
if [ -d "$ROOT/.githooks" ]; then
  git -C "$ROOT" config core.hooksPath .githooks 2>/dev/null || true
fi
APP_SRC="$ROOT/App"
MOD="$ROOT/Modules"
BUILD="$ROOT/build"
GEN="$BUILD/.generated"
APP_DIR="$BUILD/Mac 工具箱.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
EXEC="MacToolbox"

APP_NAME="Mac 工具箱"
BUNDLE_ID="com.example.mactoolbox.app"
VERSION="1.0.0"
BUILD_VERSION="1"
MIN_OS="14.0"
TARGET_ARCH="$(uname -m)"

# Safari 扩展（#05）：作为内嵌 App Extension 编进工具箱，装一次 App 即可在 Safari 启用。
SAFARI_SRC="$MOD/SafariImageSaver/OptionClickSaver"
SAFARI_APPEX="$CONTENTS/PlugIns/SafariExtension.appex"

echo "==> 解析模块清单（$MODULES_ARG）"
python3 "$ROOT/scripts/gen_modules.py" \
  --modules "$MODULES_ARG" --out "$GEN" --root "$ROOT"

# 本次是否包含 05（Safari 扩展）——决定要不要内嵌 appex。
INCLUDES_SAFARI=0
if [ "$MODULES_ARG" = "all" ]; then
  INCLUDES_SAFARI=1
else
  case ",$MODULES_ARG," in *,05,*) INCLUDES_SAFARI=1 ;; esac
fi

# App 宿主源码（固定）+ 生成注册表 + 各模块源码（来自清单）
SOURCES=(
  "$APP_SRC/main.swift"
  "$APP_SRC/ToolboxAppDelegate.swift"
  "$APP_SRC/ToolboxModule.swift"
  "$APP_SRC/StatusItemManager.swift"
  "$APP_SRC/MenuBarGroupView.swift"
  "$GEN/GeneratedModules.swift"
  "$APP_SRC/MenuBarController.swift"
  "$APP_SRC/DropCollectorPanel.swift"
  "$APP_SRC/FileFeature.swift"
  "$APP_SRC/LoginItemManager.swift"
  "$APP_SRC/ToolboxSettingsView.swift"
  "$APP_SRC/ToolboxGeneralSettingsView.swift"
)
while IFS= read -r line; do
  [ -n "$line" ] && SOURCES+=("$line")
done < "$GEN/sources.txt"

FRAMEWORKS=(
  -framework AppKit -framework SwiftUI -framework CoreGraphics
  -framework ApplicationServices -framework ServiceManagement
  -framework Foundation -framework IOKit -framework CoreAudio
  -framework AVFoundation -framework UniformTypeIdentifiers
  -framework PDFKit -framework Network -framework Security
  -framework QuickLookThumbnailing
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

# 应用图标（Resources/AppIcon.icns 由 scripts/make_icon.sh 从 SVG 生成）
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES/AppIcon.icns"
fi

# 拷贝各模块声明的资源
while IFS=$'\t' read -r src name; do
  [ -n "$src" ] && cp "$src" "$RESOURCES/$name"
done < "$GEN/resources.tsv"

# 内嵌 Safari Web Extension（#05）：工具箱本身就是扩展容器，装一次 App 即可。
if [ "$INCLUDES_SAFARI" = "1" ]; then
  echo "==> 编译并内嵌 Safari 扩展（SafariExtension.appex）"
  APPEX="$SAFARI_APPEX"
  APPEX_MACOS="$APPEX/Contents/MacOS"
  APPEX_RES="$APPEX/Contents/Resources"
  mkdir -p "$APPEX_MACOS" "$APPEX_RES"

  compile_appex() {
    local arch="$1" out="$2"
    swiftc -O -target "$arch-apple-macosx13.0" \
      -framework Foundation -framework AppKit -framework SafariServices -framework Photos \
      -Xlinker -e -Xlinker _NSExtensionMain \
      "$SAFARI_SRC/OptionClickSaver/AppSettings.swift" \
      "$SAFARI_SRC/SafariExtension/SafariWebExtensionHandler.swift" \
      -o "$out"
  }

  if [ "$ARCH_MODE" = "universal" ]; then
    mkdir -p "$BUILD/.universal"
    compile_appex arm64 "$BUILD/.universal/appex-arm64"
    compile_appex x86_64 "$BUILD/.universal/appex-x86_64"
    lipo -create -output "$APPEX_MACOS/SafariExtension" \
      "$BUILD/.universal/appex-arm64" "$BUILD/.universal/appex-x86_64"
  else
    compile_appex "$TARGET_ARCH" "$APPEX_MACOS/SafariExtension"
  fi
  chmod +x "$APPEX_MACOS/SafariExtension"

  # 生成 appex 的 Info.plist（替换 Xcode 变量），bundle id 挂到工具箱下面。
  sed -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/'"$BUNDLE_ID"'.extension/g' \
      "$SAFARI_SRC/SafariExtension/Info.plist" > "$APPEX/Contents/Info.plist"
  cp "$SAFARI_SRC/SafariExtension/Resources/"* "$APPEX_RES/"
fi

# 签名身份优先级：指定证书 > 固定自签名证书 > ad-hoc
# 兼容改名前的证书：沿用旧证书可以保留已授予的辅助功能授权，避免强制重新授权。
LOCAL_SIGN_NAME="MacToolbox Local Signing"
LOCAL_SIGN_FALLBACK="MacToolkit Local Signing"
SIGN_ARGS=()
if [ -n "${SIGN_IDENTITY:-}" ]; then
  echo "==> 签名（指定证书：$SIGN_IDENTITY）"
  SIGN_ARGS=(--force --options runtime --timestamp --sign "$SIGN_IDENTITY")
else
  for CANDIDATE in "$LOCAL_SIGN_NAME" "$LOCAL_SIGN_FALLBACK"; do
    if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "$CANDIDATE"; then
      echo "==> 签名（固定自签名证书：$CANDIDATE；TCC 授权跨构建稳定）"
      # 按指纹签名：钥匙串里万一有多个同名证书，按名字会 ambiguous 并静默回退 ad-hoc，
      # 导致辅助功能授权随每次构建失效（CGEventTap 建不起来、亮度/音量键失灵）。
      SIGN_HASH=$(security find-identity -v -p codesigning 2>/dev/null \
        | grep -F "$CANDIDATE" | head -1 | awk '{print $2}')
      SIGN_ARGS=(--force --sign "$SIGN_HASH")
      break
    fi
  done
fi
if [ ${#SIGN_ARGS[@]} -eq 0 ]; then
  echo "==> 签名（ad-hoc；辅助功能授权会随每次构建失效，建议运行 scripts/setup-signing.sh）"
  SIGN_ARGS=(--force --sign -)
fi

# 分层签名：扩展用 ad-hoc（Safari「允许未签名扩展」识别的就是 ad-hoc 签名），
# 容器用固定自签名证书（保持辅助功能 TCC 授权稳定）。
# 不能用 --deep，否则容器 entitlements 会覆盖扩展的 sandbox/group 权限。
if [ "$INCLUDES_SAFARI" = "1" ]; then
  echo "==> 签名内嵌扩展（ad-hoc）"
  codesign --force --sign - --entitlements "$SAFARI_SRC/SafariExtension/SafariExtension.entitlements" "$APPEX"
fi
codesign "${SIGN_ARGS[@]}" --entitlements "$APP_SRC/Toolbox.entitlements" "$APP_DIR"

echo "==> designated requirement:"
codesign -d -r- "$APP_DIR" 2>&1 | grep designated

# 安装到「应用程序」
INSTALLED="/Applications/$APP_NAME.app"
# 按安装目录匹配，而不是按可执行文件名：改名前的旧实例（如 MacToolkit）也要能识别并退出。
RUNNING_PATTERN="$INSTALLED/Contents/MacOS/"
if pgrep -f "$RUNNING_PATTERN" >/dev/null 2>&1; then
  echo "==> 退出正在运行的旧实例"
  pkill -f "$RUNNING_PATTERN" 2>/dev/null || true
  # 等旧进程真正退出，避免 rm -rf 后 open 复用已删除的实例。
  for _ in $(seq 1 20); do
    pgrep -f "$RUNNING_PATTERN" >/dev/null 2>&1 || break
    sleep 0.2
  done
fi
# 旧版本把 #07 四个圆环拆成独立 helper 进程；收回主 App 后这些进程不会再被拉起，
# 但升级安装时它们仍活着且画着旧图标，必须先清掉。
LEGACY_HELPER_PIDS=$(pgrep -f "StatusHelper-" 2>/dev/null || true)
if [ -n "$LEGACY_HELPER_PIDS" ]; then
  echo "==> 退出旧版 #07 状态图标进程"
  kill $LEGACY_HELPER_PIDS 2>/dev/null || true
  for _ in $(seq 1 10); do
    pgrep -f "StatusHelper-" >/dev/null 2>&1 || break
    sleep 0.2
  done
fi
echo "==> 安装到 /Applications：$INSTALLED"
rm -rf "$INSTALLED"
cp -R "$APP_DIR" "$INSTALLED"

# 安装后总是自动拉起：菜单栏 App 没有 Dock 图标，不启动就等于「凭空消失」，
# 用户也无从确认新版本是否生效。需要静默构建时加 --no-launch。
# 注意：不能依赖「构建前是否在运行」——上一次构建的 open 可能没成功，
# 状态一路传递下来就再也不启动了。
if [ "$NO_LAUNCH" -eq 0 ]; then
  echo "==> 启动工具箱"
  open -a "$INSTALLED" || echo "!! open 返回失败（继续检查进程）"

  # open 返回成功不代表进程活着（启动即崩溃也返回 0）：必须确认进程存在。
  PID=""
  for _ in $(seq 1 20); do
    PID=$(pgrep -f "$RUNNING_PATTERN" | head -1 || true)
    [ -n "$PID" ] && break
    sleep 0.25
  done
  if [ -z "$PID" ]; then
    echo "!! 启动后未检测到进程，重试一次"
    open -a "$INSTALLED" || true
    sleep 1.5
    PID=$(pgrep -f "$RUNNING_PATTERN" | head -1 || true)
  fi
  if [ -z "$PID" ]; then
    echo "!! 启动失败：进程不存在。"
    echo "   崩溃日志：ls -lt ~/Library/Logs/DiagnosticReports | grep -i toolbox"
    exit 1
  fi

  # 进程存在也可能跑的是旧实例（改名 / 残留进程都能骗过按目录前缀的匹配）。
  # 用「安装目录内本次可执行文件的完整路径」再匹配一次：
  #   目录前缀命中数 ≠ 完整路径命中数 → 同目录下还有旧名字的进程在跑。
  PREFIX_PIDS=$(pgrep -f "$RUNNING_PATTERN" | sort | tr '\n' ' ' || true)
  EXACT_PIDS=$(pgrep -f "$INSTALLED/Contents/MacOS/$EXEC" | sort | tr '\n' ' ' || true)
  if [ "$PREFIX_PIDS" != "$EXACT_PIDS" ]; then
    echo "!! 检测到安装目录下还有旧实例残留（未跑刚装的可执行文件）"
    echo "   目录内进程：${PREFIX_PIDS:-无}"
    exit 1
  fi
  echo "    自检通过：PID $PID → $INSTALLED/Contents/MacOS/$EXEC"
fi

# 陈旧检查：安装的二进制必须不早于任何源码 / 清单 / 资源，
# 否则说明改动没被真正编进去（增量缓存、旧包覆盖等），等于没改。
NEWER=$(find "$ROOT/App" "$ROOT/Resources" $(ls -d "$ROOT"/Modules/*/ 2>/dev/null) \
          -type d -name '.*' -prune -o \
          -type f \( -name '*.swift' -o -name '*.json' -o -name '*.png' -o -name '*.icns' \) \
          -newer "$INSTALLED/Contents/MacOS/$EXEC" -print -quit 2>/dev/null || true)
if [ -n "$NEWER" ]; then
  echo "!! 安装的二进制比源码旧：$NEWER"
  echo "   改动没有编进 App，等于没改。"
  exit 1
fi

echo "==> 完成：$INSTALLED"
echo "    本次模块：$MODULES_ARG"
