#!/usr/bin/env python3
"""生成扩展图标 PNG 以及容器 App 的 AppIcon.icns（纯标准库实现）。"""
import os
import struct
import zlib

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(BASE, "SafariExtension", "Resources")
APP = os.path.join(BASE, "OptionClickSaver")
os.makedirs(RES, exist_ok=True)
os.makedirs(APP, exist_ok=True)


def rounded(x, y, size, radius):
    """点 (x,y) 是否在圆角矩形内。"""
    cx = min(max(x, radius), size - radius)
    cy = min(max(y, radius), size - radius)
    return (x - cx) ** 2 + (y - cy) ** 2 <= radius ** 2


def pixel(x, y, size):
    """返回 RGBA：深色圆角底 + 白色向下箭头。"""
    u = x / size
    v = y / size
    if not rounded(x, y, size, size * 0.22):
        return (0, 0, 0, 0)
    # 渐变底色
    r = int(52 + 26 * v)
    g = int(52 + 24 * v)
    b = int(58 + 26 * v)
    # 箭头：竖杆 (u 0.47~0.53, v 0.26~0.60)
    if 0.465 <= u <= 0.535 and 0.26 <= v <= 0.62:
        return (255, 255, 255, 255)
    # 箭头：三角头部 (v 0.58~0.78)
    if 0.58 <= v <= 0.78:
        half_width = (0.78 - v) / 0.20 * 0.19
        if abs(u - 0.5) <= half_width:
            return (255, 255, 255, 255)
    # 底部托盘横线
    if 0.78 <= v <= 0.82 and 0.28 <= u <= 0.72:
        return (255, 255, 255, 255)
    return (r, g, b, 255)


def png_bytes(size):
    raw = bytearray()
    for y in range(size):
        raw.append(0)  # filter type 0
        for x in range(size):
            raw.extend(pixel(x, y, size))

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
            + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


def write_png(path, size):
    with open(path, "wb") as f:
        f.write(png_bytes(size))


for s in (16, 32, 48, 128):
    write_png(os.path.join(RES, f"icon-{s}.png"), s)

iconset = os.path.join(BASE, "AppIcon.iconset")
os.makedirs(iconset, exist_ok=True)
pairs = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for name, size in pairs:
    write_png(os.path.join(iconset, name), size)
print("generated:", iconset)
