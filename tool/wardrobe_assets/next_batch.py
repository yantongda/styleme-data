# -*- coding: utf-8 -*-
"""输出下一批待生成项的提示词（供 Agent 调 jimeng_image，不消耗积分）。

用法：python tool/wardrobe_assets/next_batch.py --count 6
输出 JSON 数组：每项含 id/style/category/main/detail/主图路径/特写路径。
"""
import argparse
import csv
import json
import os

ROOT = r"D:\StyleMe"
ASSETS = os.path.join(ROOT, "wardrobe_assets")
PROMPTS = os.path.join(ASSETS, "prompts.jsonl")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--count", type=int, default=6)
    ap.add_argument("--start", default="")
    args = ap.parse_args()
    prompts = {}
    for line in open(PROMPTS, encoding="utf-8"):
        p = json.loads(line)
        prompts[p["id"]] = p
    rows = list(csv.DictReader(open(os.path.join(ASSETS, "items.csv"), encoding="utf-8-sig")))
    if args.start:
        idx = next((i for i, r in enumerate(rows) if r["编号"] == args.start), 0)
        rows = rows[idx:]
    todo = [r for r in rows if r.get("状态") != "已生成"][:args.count]
    out = []
    for r in todo:
        p = prompts[r["编号"]]
        out.append({
            "id": r["编号"], "style": r["风格"], "category": r["品类"],
            "main": p["main"], "detail": p["detail"],
            "主图路径": r["主图路径"], "特写路径": r["特写路径"],
        })
    print(json.dumps(out, ensure_ascii=False, indent=1))
    print("TODO_TOTAL=%d BATCH=%d" % (
        sum(1 for r in rows if r.get("状态") != "已生成"), len(out)))


if __name__ == "__main__":
    main()
