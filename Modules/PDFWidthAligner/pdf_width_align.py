#!/usr/bin/env python3
"""PDF 页宽对齐工具。

把一个 PDF 内所有页面按宽度等比放大/缩小到「该 PDF 中最宽页面」的宽度。
输出文件保存在原文件同目录，命名为 <原名>_对齐宽度.pdf。

用法:
    python3 pdf_width_align.py <文件或文件夹> [更多路径...] [--force] [--suffix _对齐宽度] [--report-ok-paths]
"""

from __future__ import annotations

import argparse
import os
import sys
from datetime import datetime
from pathlib import Path

import fitz

DEFAULT_SUFFIX = "_对齐宽度"
LOG_PATH = Path.home() / "Library" / "Logs" / "PDF宽度对齐.log"
SKIP_DIR_NAMES = {".git", ".svn", ".hg", "__pycache__", "node_modules", ".workbuddy"}


def collect_pdfs(inputs: list[str], suffix: str) -> list[Path]:
    """从命令行路径中收集需要处理的 PDF（文件夹递归，大小写不敏感）。"""
    found: dict[str, Path] = {}
    for raw in inputs:
        p = Path(raw).expanduser()
        if p.is_file():
            candidates = [p]
        elif p.is_dir():
            candidates = []
            for root, dirs, files in os.walk(p):
                dirs[:] = [
                    d for d in dirs
                    if d not in SKIP_DIR_NAMES and not d.startswith(".")
                ]
                for name in files:
                    if name.startswith("."):
                        continue
                    candidates.append(Path(root) / name)
        else:
            continue

        for f in candidates:
            if f.suffix.lower() != ".pdf":
                continue
            # 跳过本工具此前生成的对齐版本，避免套娃处理
            if f.stem.endswith(suffix):
                continue
            found[str(f.resolve())] = f
    return sorted(found.values(), key=lambda x: str(x).lower())


def scale_rect(rect: fitz.Rect, factor: float) -> fitz.Rect:
    return fitz.Rect(
        rect.x0 * factor, rect.y0 * factor, rect.x1 * factor, rect.y1 * factor
    )


def scale_point(point: fitz.Point, factor: float) -> fitz.Point:
    return fitz.Point(point.x * factor, point.y * factor)


def align_one(src: Path, out: Path, suffix: str, force: bool = False) -> str:
    """对齐单个 PDF；返回状态字符串。"""
    if out.exists() and not force:
        return "skip"

    with fitz.open(src) as doc:
        if doc.is_encrypted:
            return "encrypted"
        if doc.page_count == 0:
            return "empty"

        widths = [float(page.rect.width) for page in doc]
        max_width = max(widths)
        if max_width <= 0:
            return "empty"

        result = fitz.open()
        try:
            toc = doc.get_toc(simple=True)
            metadata = doc.metadata

            for index, page in enumerate(doc):
                rect = page.rect
                factor = max_width / rect.width if rect.width > 0 else 1.0
                new_height = rect.height * factor

                new_page = result.new_page(width=max_width, height=new_height)
                new_page.show_pdf_page(new_page.rect, doc, index, keep_proportion=True)

                # 链接位置按同样比例缩放（页码不变）
                for raw_link in page.get_links():
                    link = dict(raw_link)
                    if "from" in link:
                        link["from"] = scale_rect(fitz.Rect(link["from"]), factor)
                    if "to" in link and link.get("kind") == fitz.LINK_GOTO:
                        link["to"] = scale_point(fitz.Point(link["to"]), factor)
                    try:
                        new_page.insert_link(link)
                    except Exception:
                        pass

            if toc:
                try:
                    result.set_toc(toc)
                except Exception:
                    pass
            if metadata:
                result.set_metadata(metadata)

            tmp_out = out.with_name(out.stem + ".__tmp__.pdf")
            result.save(tmp_out, garbage=4, deflate=True)
        finally:
            result.close()

        os.replace(tmp_out, out)
    return "ok"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="将 PDF 各页宽度对齐到最宽页面")
    parser.add_argument("paths", nargs="+", help="PDF 文件或文件夹（文件夹递归）")
    parser.add_argument("--force", action="store_true", help="覆盖已存在的对齐文件")
    parser.add_argument("--suffix", default=DEFAULT_SUFFIX, help="输出文件后缀，默认 _对齐宽度")
    parser.add_argument(
        "--report-ok-paths",
        action="store_true",
        help="输出成功处理的源文件绝对路径，供调用方做后续处理（每行以 OK_SOURCE: 开头）",
    )
    args = parser.parse_args(argv)

    pdfs = collect_pdfs(args.paths, args.suffix)
    counts = {"ok": 0, "skip": 0, "error": 0}
    preview: list[str] = []
    details: list[str] = []
    ok_sources: list[Path] = []
    stamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")

    for pdf in pdfs:
        out = pdf.with_name(f"{pdf.stem}{args.suffix}.pdf")
        try:
            status = align_one(pdf, out, args.suffix, args.force)
        except Exception as exc:  # 单个文件失败不影响其余文件
            status = f"error: {type(exc).__name__}: {exc}"
            counts["error"] += 1
            details.append(f"[失败] {pdf} -> {status}")
            preview.append(f"✗ {pdf.name}: {type(exc).__name__}")
            continue

        if status == "ok":
            counts["ok"] += 1
            details.append(f"[完成] {pdf} -> {out}")
            preview.append(f"✓ {pdf.name}")
            ok_sources.append(pdf.resolve())
        elif status == "skip":
            counts["skip"] += 1
            details.append(f"[跳过] {out} 已存在")
            preview.append(f"– {pdf.name}（已存在，跳过）")
        else:
            counts["error"] += 1
            details.append(f"[失败] {pdf} -> {status}")
            preview.append(f"✗ {pdf.name}: {status}")

    summary = (
        f"共发现 {len(pdfs)} 个 PDF：完成 {counts['ok']}，"
        f"跳过 {counts['skip']}，失败 {counts['error']}。"
    )

    try:
        LOG_PATH.parent.mkdir(parents=True, exist_ok=True)
        with LOG_PATH.open("a", encoding="utf-8") as log:
            log.write(f"\n===== {stamp} =====\n")
            log.write("\n".join(details) if details else "（未发现 PDF）")
            log.write(f"\n{summary}\n")
    except Exception:
        pass

    print(summary)
    if preview:
        shown = preview[:12]
        print("\n".join(shown))
        if len(preview) > len(shown):
            print(f"……另有 {len(preview) - len(shown)} 个，详见日志：{LOG_PATH}")
    else:
        print("未发现 PDF 文件。")
    print(f"日志：{LOG_PATH}")
    if args.report_ok_paths:
        for src in ok_sources:
            print(f"OK_SOURCE:{src}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
