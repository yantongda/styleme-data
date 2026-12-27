# -*- coding: utf-8 -*-
"""把 jimeng_image 生成到工作区根目录的图片归位到 wardrobe_assets/<风格>/<品类>/。

jimeng_image 只接受 prompt，不指定输出文件名；本脚本按 items.csv 的待生成项
与 prompts.jsonl 的编号顺序，把新生成的两张图片依次命名为 <编号>_main.png
与 <编号>_detail.png 并移动到对应目录。

用法：
  python tool/wardrobe_assets/collect_generated.py --prefix styleme- --start 01-上衣
"""
import argparse
import csv
import glob
import json
import os
import shutil
from PIL import Image

ROOT = r"D:\StyleMe"
ASSETS = os.path.join(ROOT, "wardrobe_assets")
EXTS = ("*.png", "*.jpg", "*.jpeg", "*.webp")


def _save_as_png(src, dst):
    """即梦返回的是 JPEG 字节却以 .png 命名；统一转为真 PNG 落盘。"""
    with Image.open(src) as im:
        im.convert("RGB").save(dst, "PNG")
    os.remove(src)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--prefix", default="", help="只收集该前缀的文件（可选）")
    ap.add_argument("--start", default="", help="从哪个编号开始，如 01-上衣")
    args = ap.parse_args()

    rows = list(csv.DictReader(open(os.path.join(ASSETS, "items.csv"), encoding="utf-8-sig")))
    if args.start:
        idx = next((i for i, r in enumerate(rows) if r["编号"] == args.start), 0)
        rows = rows[idx:]

    cands = []
    for ext in EXTS:
        cands += glob.glob(os.path.join(ROOT, args.prefix + "*" + ext))
    cands = [p for p in sorted(cands, key=os.path.getmtime) if os.path.dirname(p) == ROOT]
    if not cands:
        print("no generated images found in workspace root")
        return

    need = len(rows) * 2
    if len(cands) < need:
        print("found %d images, need %d for %d items; collecting first %d" % (
            len(cands), need, len(rows), len(cands) // 2 * 2))
    pairs = min(len(cands) // 2, len(rows))
    for i in range(pairs):
        r = rows[i]
        cdir = os.path.dirname(r["主图路径"])
        os.makedirs(cdir, exist_ok=True)
        _save_as_png(cands[2 * i], r["主图路径"])
        _save_as_png(cands[2 * i + 1], r["特写路径"])
        r["状态"] = "已生成"
        print("%s -> %s + detail" % (r["编号"], os.path.basename(r["主图路径"])))

    with open(os.path.join(ASSETS, "items.csv"), "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    print("collected %d items (%d images)" % (pairs, pairs * 2))


if __name__ == "__main__":
    main()
