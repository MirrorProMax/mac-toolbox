#!/usr/bin/env bash
# 一键核对「装的是不是最新构建、跑的是不是刚装的那个」。
# 只读，不构建、不启动、不修改任何文件。
#
# 用法：./scripts/status.sh
# 退出码：0 = 一致；1 = 有源码比二进制新 / 进程不在 / 跑的是旧实例。
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Mac 工具箱"
EXEC="MacToolbox"
INSTALLED="/Applications/$APP_NAME.app"
BIN="$INSTALLED/Contents/MacOS/$EXEC"

fail=0

# 进程已运行时长；取不到（ptrace/沙箱限制）就显示 ?，不影响判定。
etime_of() { ps -p "$1" -o etime= 2>/dev/null | tr -d ' ' || true; }

echo "== 安装 =="
if [ ! -x "$BIN" ]; then
  echo "!! 未安装：$BIN"
  exit 1
fi
echo "路径：$BIN"
echo "时间：$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$BIN")"
echo "大小：$(stat -f '%z' "$BIN") 字节"

echo
echo "== 源码 =="
NEWEST=$(find "$ROOT/App" "$ROOT/Resources" $(ls -d "$ROOT"/Modules/*/ 2>/dev/null) \
          -type d -name '.*' -prune -o \
          -type f \( -name '*.swift' -o -name '*.json' -o -name '*.png' -o -name '*.icns' \) \
          -newer "$BIN" -print 2>/dev/null || true)
if [ -n "$NEWEST" ]; then
  fail=1
  echo "!! 以下文件比二进制新（改动没编进去）："
  echo "$NEWEST" | sed 's/^/   /'
else
  echo "无（二进制是最新的）"
fi

echo
echo "== 进程 =="
PREFIX_PIDS=$(pgrep -f "$INSTALLED/Contents/MacOS/" | sort | tr '\n' ' ' || true)
EXACT_PIDS=$(pgrep -f "$BIN" | sort | tr '\n' ' ' || true)
if [ -z "$EXACT_PIDS" ]; then
  fail=1
  echo "!! 未运行：$EXEC 不在进程列表里"
elif [ "$PREFIX_PIDS" != "$EXACT_PIDS" ]; then
  fail=1
  echo "!! 有旧实例残留，目录内进程：$PREFIX_PIDS"
else
  for p in $EXACT_PIDS; do
    echo "PID $p  运行时长 $(etime_of "$p")"
  done
fi

echo
if [ "$fail" -eq 0 ]; then
  echo "==> 一致：跑的是最新构建"
else
  echo "==> 不一致：需要 ./build.sh 重新构建并启动"
fi
exit "$fail"
