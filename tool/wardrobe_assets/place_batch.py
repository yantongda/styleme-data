# -*- coding: utf-8 -*-
"""按 jimeng_image 返回的任务 ID 精确归位本批图片，并更新 items.csv。

用法：
  python tool/wardrobe_assets/place_batch.py --map batch_map.json
batch_map.json 格式：
  [{"id":"04-下装","kind":"main","task":"56702475239692"},
   {"id":"04-下装","kind":"detail","task":"56702475242508"}]
"""
import argparse
import csv
import glob
import json
import os
from PIL import Image

ROOT = r"D:\StyleMe"
ASSETS = os.path.join(ROOT, "wardrobe_assets")
OUT = os.path.join(ROOT, "jimeng-output")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--map", required=True)
    args = ap.parse_args()
    mapping = json.load(open(args.map, encoding="utf-8"))
    rows = list(csv.DictReader(open(os.path.join(ASSETS, "items.csv"), encoding="utf-8-sig")))
    byid = {r["编号"]: r for r in rows}
    placed = 0
    for item in mapping:
        code, kind, task = item["id"], item["kind"], str(item["task"])
        cands = glob.glob(os.path.join(OUT, "*" + task + "*"))
        if not cands:
            print("MISS", code, kind, task)
            continue
        src = cands[0]
        row = byid[code]
        dst = row["主图路径"] if kind == "main" else row["特写路径"]
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        with Image.open(src) as im:
            im.convert("RGB").save(dst, "PNG")
        os.remove(src)
        if kind == "main":
            row["状态"] = "已生成"
        placed += 1
        print("OK", code, kind, "->", os.path.basename(dst))
    p = os.path.join(ASSETS, "items.csv")
    with open(p, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    print("PLACED=%d/%d" % (placed, len(mapping)))


if __name__ == "__main__":
    main()
