#!/bin/bash
# 媒体助手 · 部署脚本
# 生成 ~/.hammerspoon/init.lua 加载器，指向本仓库的 src/媒体助手.lua。
# 不修改源码，重复运行安全；会备份已有的 init.lua。

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="${REPO_ROOT}/src/媒体助手.lua"
DEST="${HOME}/.hammerspoon/init.lua"

if [ ! -f "$SOURCE" ]; then
  echo "找不到源码: $SOURCE" >&2
  exit 1
fi

mkdir -p "$(dirname "$DEST")"
if [ -f "$DEST" ]; then
  cp "$DEST" "${DEST}.bak.$(date +%Y%m%d%H%M%S)"
fi

cat > "$DEST" <<EOF
-- 媒体助手 · Hammerspoon 加载器
-- 由 scripts/deploy.sh 生成；源码在仓库 src/媒体助手.lua。
require("hs.ipc")

local SOURCE = [[${SOURCE}]]
local ok, err = pcall(dofile, SOURCE)

local f = io.open("/tmp/media_assistant_load.txt", "w")
if f then
  f:write("ok=" .. tostring(ok) .. "\nerr=" .. tostring(err or "") .. "\n")
  f:close()
end

if not ok then
  print("媒体助手加载失败:", err)
  hs.alert.show("媒体助手加载失败: " .. tostring(err), 6)
end
EOF

echo "已部署加载器: $DEST"
echo "源码: $SOURCE"
echo "执行 'hs -c hs.reload()' 或在 Hammerspoon 菜单中 reload 生效。"
