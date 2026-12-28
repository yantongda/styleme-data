# -*- coding: utf-8 -*-
"""按 taxonomy.json 生成图鉴母版提示词、items.csv 与目录骨架。

标签体系是数据不是代码：新增/合并/停用风格只改 taxonomy.json 并升版本。
拍摄层（主提示词前缀与固定参数）锁死在 taxonomy.json，脚本不写死任何风格词。
不调用任何生成接口、不消耗积分。
"""
import argparse
import csv
import json
import os

ROOT = r"D:\StyleMe"
ASSETS = os.path.join(ROOT, "wardrobe_assets")
FIELDS = ["编号", "风格", "品类", "品名", "材质", "版型", "工艺", "色系", "色号",
          "搭配", "场景", "主图路径", "特写路径", "状态", "标签版本"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--taxonomy", default=os.path.join(ASSETS, "taxonomy.json"))
    args = ap.parse_args()
    tax = json.load(open(args.taxonomy, encoding="utf-8"))
    ver = tax["version"]
    styles = [s for s in tax["styles"] if s.get("status", "active") == "active"]
    categories = tax["categories"]
    master = tax["master_prompt"]
    suffix = tax["detail_suffix"]

    rows, prompts = [], []
    old_status = {}
    old_csv = os.path.join(ASSETS, "items.csv")
    if os.path.exists(old_csv):
        for r in csv.DictReader(open(old_csv, encoding="utf-8-sig")):
            old_status[r["编号"]] = r.get("状态", "待生成")
    for s in styles:
        sdir = os.path.join(ASSETS, s["name"])
        items = tax["items"].get(s["id"], {})
        for cat in categories:
            if cat not in items:
                continue
            name, material, fit, craft, color_name, pairing, scene = items[cat]
            cdir = os.path.join(sdir, cat)
            os.makedirs(cdir, exist_ok=True)
            code = "%s-%s" % (s["id"], cat)
            subject = "%s，%s，%s，%s，%s" % (name, material, fit, craft, color_name)
            base = master.replace("{style}", s["segment"]).replace("{subject}", subject)
            prompts.append({
                "id": code, "style": s["name"], "category": cat, "taxonomy_version": ver,
                "main": base, "detail": base + suffix,
                "dir": os.path.relpath(cdir, ROOT).replace("\\", "/"),
                "main_file": code + "_main.png", "detail_file": code + "_detail.png",
            })
            gen_path = os.path.join(cdir, code + "_main.png")
            rows.append({
                "编号": code, "风格": s["name"], "品类": cat, "品名": name,
                "材质": material, "版型": fit, "工艺": craft, "色系": color_name,
                "色号": s.get("hex", "#CCCCCC"), "搭配": pairing, "场景": scene,
                "主图路径": os.path.join(cdir, code + "_main.png"),
                "特写路径": os.path.join(cdir, code + "_detail.png"),
                "状态": "已生成" if os.path.exists(gen_path) else old_status.get(code, "待生成"),
                "标签版本": ver,
            })
    with open(os.path.join(ASSETS, "items.csv"), "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS)
        w.writeheader()
        w.writerows(rows)
    with open(os.path.join(ASSETS, "prompts.jsonl"), "w", encoding="utf-8") as f:
        for p in prompts:
            f.write(json.dumps(p, ensure_ascii=False) + "\n")
    print("taxonomy v%s styles=%d categories=%d items=%d prompts=%d" % (
        ver, len(styles), len(categories), len(rows), len(prompts) * 2))


if __name__ == "__main__":
    main()
