# -*- coding: utf-8 -*-
"""从 items.csv 生成 Flutter 端授权图清单（只收录状态=已生成的条目）。

输出：lib/core/unified/generated_asset_manifest.dart
"""
import csv
import os

ROOT = r"D:\StyleMe"
CSV = os.path.join(ROOT, "wardrobe_assets", "items.csv")
OUT = os.path.join(ROOT, "lib", "core", "unified", "generated_asset_manifest.dart")
CAT_CODE = {"上衣": "Top", "下装": "Bottom", "外套": "Outer", "鞋": "Shoes", "包": "Bag"}


def const_name(code, suffix):
    sid, cat = code.split("-", 1)
    return "kAsset" + sid + CAT_CODE.get(cat, "Item") + suffix


def main():
    rows = list(csv.DictReader(open(CSV, encoding="utf-8-sig")))
    main_map, detail_map = {}, {}
    for r in rows:
        if r.get("状态") != "已生成":
            continue
        code = r["编号"]
        rel_main = os.path.relpath(r["主图路径"], ROOT).replace("\\", "/")
        rel_detail = os.path.relpath(r["特写路径"], ROOT).replace("\\", "/")
        if os.path.exists(os.path.join(ROOT, rel_main)):
            main_map[code] = rel_main
        if os.path.exists(os.path.join(ROOT, rel_detail)):
            detail_map[code] = rel_detail
    lines = [
        "// 由 tool/wardrobe_assets/gen_flutter_manifest.py 生成，勿手改。",
        "// 仅收录 items.csv 中状态=已生成的授权图；其余品类回退色块示意图。",
        "library;",
        "",
        "const Map<String, String> kAuthorizedMainImages = <String, String>{",
    ]
    for k in sorted(main_map):
        lines.append("  '%s': '%s'," % (k, main_map[k]))
    lines += ["};", "", "const Map<String, String> kAuthorizedDetailImages = <String, String>{"]
    for k in sorted(detail_map):
        lines.append("  '%s': '%s'," % (k, detail_map[k]))
    lines += ["};", ""]
    for k, v in sorted(main_map.items()):
        name = const_name(k, "Main")
        lines.append("const String %s = '%s';" % (name, v))
    for k, v in sorted(detail_map.items()):
        name = const_name(k, "Detail")
        lines.append("const String %s = '%s';" % (name, v))
    lines.append("")
    with open(OUT, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    print("generated", OUT, "main=%d detail=%d" % (len(main_map), len(detail_map)))


if __name__ == "__main__":
    main()
