#!/usr/bin/env bash
#
# 从 Resources/AppIcon.svg 生成 Resources/AppIcon.icns。
# 只依赖 macOS 自带工具（swiftc / NSImage / iconutil），无第三方依赖、无本机绝对路径。
# 用法：./scripts/make_icon.sh
set -eo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SVG="$ROOT/Resources/AppIcon.svg"
OUT="$ROOT/Resources/AppIcon.icns"

if [ ! -f "$SVG" ]; then
  echo "缺少 $SVG" >&2; exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"

# NSImage 原生支持 SVG（macOS 11+），按目标尺寸矢量渲染，不做位图缩放。
cat > "$TMP/render.swift" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
guard args.count == 4, let size = Int(args[3]) else { exit(1) }
guard let img = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write("SVG 加载失败：\(args[1])\n".data(using: .utf8)!); exit(1)
}
let s = CGFloat(size)
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
rep.size = NSSize(width: s, height: s)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
img.draw(in: NSRect(x: 0, y: 0, width: s, height: s))
NSGraphicsContext.restoreGraphicsState()
guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
try! data.write(to: URL(fileURLWithPath: args[2]))
SWIFT
swiftc "$TMP/render.swift" -o "$TMP/render"

render_size() { "$TMP/render" "$SVG" "$ICONSET/$1" "$2"; }
render_size icon_16x16.png      16
render_size icon_16x16@2x.png   32
render_size icon_32x32.png      32
render_size icon_32x32@2x.png   64
render_size icon_128x128.png   128
render_size icon_128x128@2x.png 256
render_size icon_256x256.png   256
render_size icon_256x256@2x.png 512
render_size icon_512x512.png   512
render_size icon_512x512@2x.png 1024

iconutil -c icns "$ICONSET" -o "$OUT"
echo "==> 已生成 $OUT"
