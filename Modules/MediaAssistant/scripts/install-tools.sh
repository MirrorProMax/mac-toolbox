#!/bin/bash
# 媒体助手 · 依赖工具安装脚本（Apple Silicon / macOS）
# 从源码编译 m1ddc（DDC/CI 控制）与 showosd（原生亮度 OSD）到 ~/.local/bin。
# 不写入项目目录，避免把二进制提交进 Git。

set -euo pipefail

BIN_DIR="${HOME}/.local/bin"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$BIN_DIR"

echo "==> 编译 m1ddc"
git clone --depth 1 https://github.com/waydabber/m1ddc.git "$TMP_DIR/m1ddc"
make -C "$TMP_DIR/m1ddc"
install -m 755 "$TMP_DIR/m1ddc/m1ddc" "$BIN_DIR/m1ddc"

echo "==> 编译 showosd"
git clone --depth 1 https://github.com/waydabber/showosd.git "$TMP_DIR/showosd"
cd "$TMP_DIR/showosd"
swift build --disable-sandbox \
  -Xswiftc -F"$PWD/Sources" \
  -Xswiftc -F/System/Library/PrivateFrameworks \
  -Xswiftc -framework -Xswiftc OSD \
  -Xswiftc -import-objc-header -Xswiftc Sources/Bridging-Header.h
install -m 755 "$TMP_DIR/showosd/.build/arm64-apple-macosx/debug/showosd" "$BIN_DIR/showosd"

echo "==> 验证"
"$BIN_DIR/m1ddc" display list
"$BIN_DIR/m1ddc" get luminance
echo "工具已安装到 $BIN_DIR"
