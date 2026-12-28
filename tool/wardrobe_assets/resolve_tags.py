# -*- coding: utf-8 -*-
"""标签迁移与归一化：把用户衣橱旧标签按 taxonomy.json 的别名/合并规则映射到当前版本。

用法：
  python tool/wardrobe_assets/resolve_tags.py --in raw_tags.json --out wardrobe_assets/wardrobe_tag_counts.json

输入 raw_tags.json 示例（来自本机 wardrobe_items 或导出）：
  {"total": 23, "by_style": {"商务": 4, "通勤": 3, "法式": 5},
   "by_category": {"上衣": 8, "outer": 3}, "by_color": {"燕麦灰": 2}}
输出为当前 taxonomy 版本下的标签计数，供 build_cards.py 在图鉴页显示「衣橱件数 · 按标签分」。
"""
import argparse
import json
import os

ROOT = r"D:\StyleMe"
ASSETS = os.path.join(ROOT, "wardrobe_assets")


def build_alias_map(tax):
    alias = {}
    for s in tax["styles"]:
        name = s["name"]
        alias[name] = name
        for a in s.get("aliases", []):
            alias[a] = name
        if s.get("merged_into"):
            alias[name] = s["merged_into"]
    for m in tax.get("migrations", []):
        for old, new in m.get("tag_renames", {}).items():
            alias[old] = alias.get(new, new)
    return alias


def normalize(group, data, alias, tax):
    out = {}
    vocab = tax.get("vocabularies", {})
    group_name = {
        "by_style": "风格", "by_category": "品类", "by_color": "色系",
        "by_material": "材质", "by_fit": "版型", "by_craft": "工艺",
        "by_pattern": "图案", "by_season": "季节", "by_occasion": "场合",
    }.get(group)
    allowed = set(vocab.get(group_name, [])) if group_name else set()
    for k, v in data.items():
        key = str(k)
        if group == "by_style":
            key = alias.get(key, key)
        elif group == "by_category":
            cn = {"top": "上衣", "bottom": "下装", "outer": "外套", "shoes": "鞋",
                  "bag": "包", "accessory": "配饰"}.get(key.lower())
            if cn:
                key = cn
        elif allowed and key not in allowed:
            for c in sorted(allowed):
                if c and key in c:
                    key = c
                    break
        out[key] = out.get(key, 0) + int(v)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--in", dest="inp", default=os.path.join(ASSETS, "raw_tags.json"))
    ap.add_argument("--out", dest="out", default=os.path.join(ASSETS, "wardrobe_tag_counts.json"))
    ap.add_argument("--taxonomy", default=os.path.join(ASSETS, "taxonomy.json"))
    args = ap.parse_args()
    tax = json.load(open(args.taxonomy, encoding="utf-8"))
    raw = json.load(open(args.inp, encoding="utf-8"))
    alias = build_alias_map(tax)
    result = {"taxonomy_version": tax["version"], "total": int(raw.get("total", 0))}
    groups = ["by_style", "by_category", "by_color"] + [
        "by_" + g for g in ("material", "fit", "craft", "pattern", "season", "occasion")
    ]
    for group in groups:
        result[group] = normalize(group, raw.get(group, {}), alias, tax)
    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    json.dump(result, open(args.out, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    print("normalized to v%s -> %s" % (tax["version"], args.out))
    for g in groups:
        print(" ", g, result[g])


if __name__ == "__main__":
    main()
