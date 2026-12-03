#!/usr/bin/env python3
"""读取各模块 manifest.json，按选中清单生成构建期文件。

输出：
1. <build-dir>/GeneratedModules.swift  —— 模块注册表（App 层唯一依赖的生成代码）
2. <build-dir>/sources.txt             —— 本次参与编译的 Swift 源文件列表（每行一个绝对路径）
3. <build-dir>/resources.txt           —— 需要拷进 App 的资源（每行「源路径<TAB>目标文件名」）

用法：
  python3 scripts/gen_modules.py --modules 01,02,05 --out build/.generated --root /path/to/repo
  python3 scripts/gen_modules.py --modules all --out build/.generated --root /path/to/repo
"""
import argparse
import json
from pathlib import Path


def parse_args():
    p = argparse.ArgumentParser()
    p.add_argument("--modules", required=True, help="逗号分隔的模块编号，或 all")
    p.add_argument("--out", required=True, help="生成文件输出目录")
    p.add_argument("--root", required=True, help="仓库根目录")
    return p.parse_args()


def main():
    args = parse_args()
    root = Path(args.root)
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    modules_dir = root / "Modules"

    # 读取全部模块清单
    manifests = []
    for manifest in sorted(modules_dir.glob("*/manifest.json")):
        data = json.loads(manifest.read_text(encoding="utf-8"))
        data["_dir"] = manifest.parent
        manifests.append(data)

    by_code = {m["code"]: m for m in manifests}
    if args.modules.strip() == "all":
        selected_codes = sorted(m["code"] for m in manifests if m.get("kind") == "feature")
    else:
        selected_codes = [c.strip() for c in args.modules.split(",") if c.strip()]

    # 校验编号
    for code in selected_codes:
        if code not in by_code:
            raise SystemExit(f"未知模块编号：{code}。可用：{', '.join(sorted(by_code))}")

    # Core 始终包含
    core = [m for m in manifests if m.get("kind") == "core"]
    selected = [by_code[c] for c in selected_codes if by_code[c].get("kind") == "feature"]

    sources = []
    resources = []
    for m in core + selected:
        base = m["_dir"]
        for src in m.get("sources", []):
            p = base / src
            if not p.exists():
                raise SystemExit(f"模块 {m['code']} 的源文件不存在：{p}")
            sources.append(str(p.resolve()))
        for res in m.get("resources", []):
            p = base / res
            if not p.exists():
                raise SystemExit(f"模块 {m['code']} 的资源不存在：{p}")
            resources.append((str(p.resolve()), p.name))

    # 生成注册表
    registrations = "\n".join(
        f"        {m['moduleClass']}()," for m in selected if m.get("moduleClass")
    )
    swift = f"""// 自动生成，请勿手工编辑。由 scripts/gen_modules.py 依据 manifest.json 生成。
// 本次编译包含的模块：{', '.join(m['code'] + ' ' + m['name'] for m in selected) or '（无）'}
import Foundation

enum GeneratedModules {{
    static func install(into registry: ModuleRegistry) {{
        let modules: [ToolboxModule] = [
{registrations}
        ]
        registry.install(modules)
    }}
}}
"""
    (out / "GeneratedModules.swift").write_text(swift, encoding="utf-8")
    (out / "sources.txt").write_text("\n".join(sources) + "\n", encoding="utf-8")
    (out / "resources.tsv").write_text(
        "\n".join(f"{s}\t{n}" for s, n in resources) + ("\n" if resources else ""),
        encoding="utf-8")

    print(f"模块：{', '.join(m['code'] for m in selected) or '（无）'}")
    print(f"源文件：{len(sources)} 个，资源：{len(resources)} 个")


if __name__ == "__main__":
    main()
