#!/bin/bash
# 媒体助手 · Swift 版安装与切换脚本
# 1) 停用 Hammerspoon 加载器（备份后写空配置，避免两套亮度键拦截冲突）
# 2) 安装 媒体助手.app 到 /Applications
# 3) 提示辅助功能授权
# 回退：见 README「回退到 Hammerspoon 版」。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_SRC="$ROOT/build/媒体助手.app"
APP_DST="/Applications/媒体助手.app"
HS_INIT="$HOME/.hammerspoon/init.lua"
STAMP="$(date +%Y%m%d%H%M%S)"

if [ ! -d "$APP_SRC" ]; then
  echo "找不到构建产物 $APP_SRC，请先运行 scripts/build.sh" >&2
  exit 1
fi

echo "==> 备份 Hammerspoon 加载器"
if [ -f "$HS_INIT" ]; then
  cp "$HS_INIT" "${HS_INIT}.swift-switch.${STAMP}"
fi

echo "==> 停用 Hammerspoon 加载器（保留备份）"
cat > "$HS_INIT" <<'EOF'
-- 已切换到 Swift 原生版「媒体助手」（/Applications/媒体助手.app）。
-- Hammerspoon 配置已停用，避免亮度键被双重拦截。
-- 回退方法见仓库 README「回退到 Hammerspoon 版」。
EOF

echo "==> 安装 Swift 版到 $APP_DST"
if [ -d "$APP_DST" ]; then
  rm -rf "$APP_DST"
fi
cp -R "$APP_SRC" "$APP_DST"

echo "==> 卸载旧版 DDC 工具依赖（Swift 版内置，不再需要）"
# 不删除 ~/.local/bin 下的工具，避免影响其他脚本；仅说明。

echo "==> 完成"
echo "下一步："
echo "  1. 打开 系统设置 → 隐私与安全性 → 辅助功能，勾选 /Applications/媒体助手.app"
echo "  2. 运行: open -a /Applications/媒体助手.app"
echo "  3. 验证: /Applications/媒体助手.app/Contents/MacOS/MediaAssistant --selfcheck"
echo "回退: 把 ~/.hammerspoon/init.lua.swift-switch.* 恢复为 init.lua，然后 hs -c 'hs.reload()'"
