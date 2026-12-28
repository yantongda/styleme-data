# -*- coding: utf-8 -*-
"""Pillow 拼卡脚本：读 items.csv + 主图/特写，按固定 7 字段模板排图鉴卡。

用法：
  python tool/wardrobe_assets/build_cards.py --layout 2x2
  python tool/wardrobe_assets/build_cards.py --layout row --only 极简通勤
字段顺序固定：品名 / 材质 / 版型 / 工艺 / 色号+色块 / 搭配 / 场景；
卡片骨架（底色、边距、字号层级、标签样式、信息栏顺序）全风格一致。
"""
import argparse
import csv
import json
import os
from PIL import Image, ImageDraw, ImageFont

ROOT = r"D:\StyleMe"
ASSETS = os.path.join(ROOT, "wardrobe_assets")
OUT = os.path.join(ASSETS, "cards")
FONT = r"C:\Windows\Fonts\msyh.ttc"
FONT_BOLD = r"C:\Windows\Fonts\msyhbd.ttc"

BG = "#FFFFFF"
CARD_BG = "#F7F7F5"
INK = "#2B2622"
SUB = "#6E655C"
ACCENT = "#C96A45"
LINE = "#E5E2DC"


def f(size, bold=False):
    return ImageFont.truetype(FONT_BOLD if bold else FONT, size)


def load_fit(path, size):
    if not os.path.exists(path):
        im = Image.new("RGB", (size, size), CARD_BG)
        d = ImageDraw.Draw(im)
        d.rectangle([8, 8, size - 8, size - 8], outline=LINE, width=2)
        d.text((size // 2, size // 2), "待生成", font=f(20), fill=SUB, anchor="mm")
        return im
    im = Image.open(path).convert("RGB")
    im.thumbnail((size, size), Image.Resampling.LANCZOS)
    canvas = Image.new("RGB", (size, size), CARD_BG)
    canvas.paste(im, ((size - im.width) // 2, (size - im.height) // 2))
    return canvas


def draw_card(row, total=40, tag_counts=None):
    W, H = 460, 610
    im = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([0, 0, W - 1, H - 1], radius=16, outline=LINE, width=2)

    # 顶部标签：风格 + 编号
    d.text((20, 18), "[%s] %s" % (row["编号"].split("-")[0], row["风格"]), font=f(16, True), fill=INK)
    d.text((W - 92, 18), "#%02d/%d" % (row["_index"], total), font=f(14), fill=SUB)
    d.line([(20, 48), (W - 20, 48)], fill=LINE, width=1)

    # 主图 + 特写小窗（固定 1:1 与位置）
    main = load_fit(row["主图路径"], 240)
    detail = load_fit(row["特写路径"], 136)
    im.paste(main, (20, 62))
    im.paste(detail, (274, 62))
    d.text((274, 206), "局部微距特写", font=f(12), fill=SUB)

    # 固定 7 字段，顺序永不改变
    y = 318
    d.text((20, y), row["品名"], font=f(22, True), fill=INK)
    y += 34
    fields = [
        ("材质", row["材质"]),
        ("版型", row["版型"]),
        ("工艺", row["工艺"]),
        ("色号", row["色系"]),
        ("搭配", row["搭配"]),
        ("场景", row["场景"]),
    ]
    for label, value in fields:
        d.text((20, y), label, font=f(14, True), fill=SUB)
        d.text((72, y), value, font=f(15), fill=INK)
        if label == "色号":
            hexv = row.get("色号", "#CCCCCC").lstrip("#")
            try:
                rgb = tuple(int(hexv[i:i + 2], 16) for i in (0, 2, 4))
            except Exception:
                rgb = (200, 200, 200)
            d.rounded_rectangle([W - 96, y + 1, W - 74, y + 19], radius=4, fill=rgb, outline=LINE)
        y += 30
    d.line([(20, 514), (W - 20, 514)], fill=LINE, width=1)
    # 色卡条：同色系 5 阶明暗（不是单一色块）
    base = rgb if "rgb" in locals() else (200, 200, 200)
    for i in range(5):
        k = 0.62 + i * 0.115
        c = tuple(max(0, min(255, int(v * k))) for v in base)
        d.rectangle([20 + i * 36, 528, 20 + i * 36 + 34, 542], fill=c, outline=LINE)
    d.text((W - 150, 524), "¥ ___ 占位", font=f(14), fill=SUB)
    # 衣橱件数 · 按标签分（只显示与当前卡片相关的标签计数）
    tc = tag_counts or {}
    parts = ["衣橱 %d 件" % tc.get("total", 0)]
    for key in ("风格", "品类", "色系", "材质", "版型", "工艺"):
        counts = tc.get("by_" + {"风格": "style", "品类": "category", "色系": "color",
                                 "材质": "material", "版型": "fit", "工艺": "craft"}[key], {})
        val = row.get(key, "")
        if val and val in counts:
            parts.append("%s %d" % (val, counts[val]))
    d.text((20, 562), " · ".join(parts), font=f(13, True), fill=ACCENT)
    return im


def draw_tag_summary(tag_counts, path):
    tc = tag_counts or {}
    W = 620
    groups = [(label + "标签", tc.get("by_" + key, {})) for label, key in [
        ("风格", "style"), ("品类", "category"), ("色系", "color"),
        ("材质", "material"), ("版型", "fit"), ("工艺", "craft"),
        ("图案", "pattern"), ("季节", "season"), ("场合", "occasion"),
    ] if tc.get("by_" + key)]
    H = 90 + sum(40 + len(d) * 30 for _, d in groups)
    im = Image.new("RGB", (W, H), "#EFEDEA")
    d = ImageDraw.Draw(im)
    d.text((24, 20), "衣橱件数 · 按标签分", font=f(22, True), fill=INK)
    d.text((24, 52), "合计 %d 件（来自本机 wardrobe_items 标签统计）" % tc.get("total", 0), font=f(14), fill=SUB)
    y = 88
    for title, data in groups:
        d.text((24, y), title, font=f(16, True), fill=ACCENT)
        y += 28
        for k, v in sorted(data.items(), key=lambda kv: -kv[1]):
            d.text((36, y), k, font=f(15), fill=INK)
            d.rounded_rectangle([260, y + 3, 260 + min(280, v * 12), y + 18], radius=6, fill="#C96A45")
            d.text((550, y), "%d 件" % v, font=f(14, True), fill=INK, anchor="ra")
            y += 30
        y += 12
    im.save(path)
    print("saved", path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--layout", choices=["2x2", "row"], default="2x2")
    ap.add_argument("--only", default="")
    ap.add_argument("--tag-counts", default=os.path.join(ASSETS, "wardrobe_tag_counts.json"))
    args = ap.parse_args()
    tag_counts = None
    if os.path.exists(args.tag_counts):
        tag_counts = json.load(open(args.tag_counts, encoding="utf-8"))
    rows = list(csv.DictReader(open(os.path.join(ASSETS, "items.csv"), encoding="utf-8-sig")))
    if args.only:
        rows = [r for r in rows if args.only in r["风格"]]
    os.makedirs(OUT, exist_ok=True)
    for i, r in enumerate(rows, 1):
        r["_index"] = i
    cards = [draw_card(r, len(rows), tag_counts) for r in rows]
    cw, ch = cards[0].size
    gap = 20
    if args.layout == "2x2":
        cols = 2
        sheets = [cards[i:i + 4] for i in range(0, len(cards), 4)]
        for si, group in enumerate(sheets, 1):
            rows_n = (len(group) + 1) // 2
            sheet = Image.new("RGB", (cols * cw + (cols + 1) * gap, rows_n * ch + (rows_n + 1) * gap), "#EFEDEA")
            for i, c in enumerate(group):
                sheet.paste(c, (gap + (i % 2) * (cw + gap), gap + (i // 2) * (ch + gap)))
            out = os.path.join(OUT, "cards_2x2_%02d.png" % si)
            sheet.save(out)
            print("saved", out)
    else:
        for r, c in zip(rows, cards):
            out = os.path.join(OUT, "%s_%s.png" % (r["编号"], r["风格"]))
            c.save(out)
            print("saved", out)
    if tag_counts:
        draw_tag_summary(tag_counts, os.path.join(OUT, "tag_summary.png"))


if __name__ == "__main__":
    main()
