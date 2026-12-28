# -*- coding: utf-8 -*-
"""把 40 件图鉴 + 60 维核心标签导出为 ml/dataset.py 可直接消费的 CSV。

输出：ml/data/wardrobe_gallery.csv（image,labels）
image 为相对 ml/data 的路径（指向 wardrobe_assets 原图，不重复占空间）；
labels 为 ml/attributes_schema.py 的 60 维多标签裸值，分号分隔。
"""
import csv
import json
import os
import sys

ROOT = r"D:\StyleMe"
sys.path.insert(0, os.path.join(ROOT, "ml"))
import attributes_schema  # noqa: E402

ASSETS = os.path.join(ROOT, "wardrobe_assets")
OUT_DIR = os.path.join(ROOT, "ml", "data")
OUT = os.path.join(OUT_DIR, "wardrobe_gallery.csv")


def main():
    labels, n, group_of = attributes_schema.build_attribute_index()
    vectors = {}
    for line in open(os.path.join(ASSETS, "attribute_vectors.jsonl"), encoding="utf-8"):
        o = json.loads(line)
        vectors[o["id"]] = o
    rows = list(csv.DictReader(open(os.path.join(ASSETS, "items.csv"), encoding="utf-8-sig")))
    os.makedirs(OUT_DIR, exist_ok=True)
    out = []
    for r in rows:
        if r.get("状态") != "已生成":
            continue
        code = r["编号"]
        v = vectors.get(code)
        if v is None or len(v["vector"]) != n:
            continue
        labs = v["labels"]
        for l in labs:
            assert l in group_of, "非核心标签: %s" % l
        img = os.path.relpath(r["主图路径"], OUT_DIR).replace("\\", "/")
        abs_img = os.path.normpath(os.path.join(OUT_DIR, img))
        assert os.path.exists(abs_img), "缺主图: %s" % abs_img
        out.append({"image": img, "labels": ";".join(labs)})
    with open(OUT, "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["image", "labels"])
        w.writeheader()
        w.writerows(out)
    print("exported %d rows x %d dims -> %s" % (len(out), n, OUT))


if __name__ == "__main__":
    main()
