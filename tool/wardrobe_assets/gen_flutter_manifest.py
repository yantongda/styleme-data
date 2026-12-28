# -*- coding: utf-8 -*-
"""从 items.csv 生成 Flutter 端授权图清单，并导出轻量内置图到 assets/gallery/。

只收录状态=已生成的条目；缩放到 512x512 PNG 以控制包体，
输出：assets/gallery/ + lib/core/unified/generated_asset_manifest.dart
"""
import csv
import json
import os
from PIL import Image

ROOT = r"D:\StyleMe"
CSV = os.path.join(ROOT, "wardrobe_assets", "items.csv")
GALLERY = os.path.join(ROOT, "assets", "gallery")
OUT = os.path.join(ROOT, "lib", "core", "unified", "generated_asset_manifest.dart")
VECTORS = os.path.join(ROOT, "wardrobe_assets", "attribute_vectors.jsonl")
CAT_CODE = {"上衣": "Top", "下装": "Bottom", "外套": "Outer", "鞋": "Shoes", "包": "Bag"}
SIZE = 512


def const_name(code, suffix):
    sid, cat = code.split("-", 1)
    return "kAsset" + sid + CAT_CODE.get(cat, "Item") + suffix


def ascii_code(code):
    sid, cat = code.split("-", 1)
    return sid + "-" + CAT_CODE.get(cat, "Item")


def export(src, dst):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    with Image.open(src) as im:
        im.convert("RGB").resize((SIZE, SIZE), Image.Resampling.LANCZOS).save(dst, "PNG", optimize=True)


def main():
    rows = list(csv.DictReader(open(CSV, encoding="utf-8-sig")))
    main_map, detail_map = {}, {}
    for r in rows:
        if r.get("状态") != "已生成":
            continue
        code = r["编号"]
        for kind, src, dst_map in [
            ("main", r["主图路径"], main_map),
            ("detail", r["特写路径"], detail_map),
        ]:
            src_abs = os.path.join(ROOT, src)
            if not os.path.exists(src_abs):
                continue
            rel = "assets/gallery/%s_%s.png" % (ascii_code(code), kind)
            export(src_abs, os.path.join(ROOT, rel))
            dst_map[code] = rel
    lines = [
        "// 由 tool/wardrobe_assets/gen_flutter_manifest.py 生成，勿手改。",
        "// 仅收录 items.csv 中状态=已生成的授权图（512x512），其余品类回退色块示意图。",
        "library;",
        "",
    ]
    for k, v in sorted(main_map.items()):
        lines.append("const String %s = '%s';" % (const_name(k, "Main"), v))
    lines.append("")
    for k, v in sorted(detail_map.items()):
        lines.append("const String %s = '%s';" % (const_name(k, "Detail"), v))
    lines += [
        "",
        "const Map<String, String> kAuthorizedMainImages = <String, String>{",
    ]
    for k in sorted(main_map):
        lines.append("  '%s': %s," % (k, const_name(k, "Main")))
    lines += ["};", "", "const Map<String, String> kAuthorizedDetailImages = <String, String>{"]
    for k in sorted(detail_map):
        lines.append("  '%s': %s," % (k, const_name(k, "Detail")))
    lines += ["};", ""]
    # 60 维核心标签（来自 attribute_vectors.jsonl）
    labels_by_code = {}
    if os.path.exists(VECTORS):
        for line in open(VECTORS, encoding="utf-8"):
            o = json.loads(line)
            labels_by_code[o["id"]] = o.get("labels", [])
    lines += ["// 60 维多标签核心（ml/attributes_schema.py）命中的显著标签",
              "const Map<String, List<String>> kAuthorizedCoreLabels = <String, List<String>>{"]
    for k in sorted(labels_by_code):
        vals = ", ".join("'%s'" % v for v in labels_by_code[k])
        lines.append("  '%s': <String>[%s]," % (k, vals))
    lines += ["};", ""]
    lines += ["/// 来自 taxonomy.json 的流行风格条目（active=已排期，planned=趋势候选）",
              "class TrendStyle {",
              "  const TrendStyle({required this.id, required this.name, required this.status,",
              "      required this.segment, required this.color, required this.hex});",
              "  final String id;",
              "  final String name;",
              "  final String status;",
              "  final String segment;",
              "  final String color;",
              "  final String hex;",
              "  bool get isTrend => status == 'planned';",
              "}", ""]
    # 趋势池：直接来自 taxonomy.json 的 styles（active + planned）
    tax = json.load(open(os.path.join(ROOT, "wardrobe_assets", "taxonomy.json"), encoding="utf-8"))
    lines += ["// 当前流行趋势池（来自 taxonomy.json，改数据即改推荐）",
              "const List<TrendStyle> kTrendCatalog = <TrendStyle>["]
    for s in tax["styles"]:
        lines.append(
            "  TrendStyle(id: '%s', name: '%s', status: '%s', segment: '%s', color: '%s', hex: '%s'),"
            % (s["id"], s["name"], s.get("status", "active"), s["segment"], s.get("color", ""), s.get("hex", "#CCCCCC"))
        )
    lines += ["];", ""]
    # 图鉴编号 → 风格名
    style_by_code = {}
    for r in rows:
        if r.get("状态") == "已生成":
            style_by_code[r["编号"]] = r["风格"]
    lines += ["const Map<String, String> kAuthorizedStyleByCode = <String, String>{"]
    for k in sorted(style_by_code):
        lines.append("  '%s': '%s'," % (k, style_by_code[k]))
    lines += ["};", ""]
    with open(OUT, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    total = sum(os.path.getsize(os.path.join(GALLERY, f)) for f in os.listdir(GALLERY))
    print("generated %s main=%d detail=%d gallery=%.2f MB" % (
        OUT, len(main_map), len(detail_map), total / 1048576))


if __name__ == "__main__":
    main()
