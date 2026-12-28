# -*- coding: utf-8 -*-
"""生成已生成授权图的总览页（主图 + 纯微距特写并排，按风格顺序）。"""
import csv
import os
from PIL import Image, ImageDraw, ImageFont

ROOT = r"D:\StyleMe"
ASSETS = os.path.join(ROOT, "wardrobe_assets")
OUT = os.path.join(ASSETS, "cards", "generated_overview.png")
FONT = r"C:\Windows\Fonts\msyh.ttc"
FONT_BOLD = r"C:\Windows\Fonts\msyhbd.ttc"


def f(size, bold=False):
    return ImageFont.truetype(FONT_BOLD if bold else FONT, size)


def main():
    rows = [r for r in csv.DictReader(open(os.path.join(ASSETS, "items.csv"), encoding="utf-8-sig"))
            if r.get("状态") == "已生成"]
    cols = 2
    cw = 580
    ch = 330
    gap = 24
    lines = (len(rows) + cols - 1) // cols
    W = cols * cw + (cols + 1) * gap
    H = 90 + lines * (ch + gap) + gap
    sheet = Image.new("RGB", (W, H), "#EFEDEA")
    d = ImageDraw.Draw(sheet)
    d.text((gap, 24), "StyleMe 已生成授权图总览", font=f(28, True), fill="#2B2622")
    d.text((gap, 60), "共 %d 件 · 主图 + 纯微距特写 · 拍摄层统一（#F7F7F5 / 90°俯拍 / 窗光）" % len(rows),
           font=f(15), fill="#6E655C")
    for i, r in enumerate(rows):
        x = gap + (i % cols) * (cw + gap)
        y = 90 + gap + (i // cols) * (ch + gap)
        d.rounded_rectangle([x, y, x + cw, y + ch], radius=14, fill="#FFFFFF", outline="#E5E2DC", width=2)
        d.text((x + 16, y + 12), "[%s] %s · %s" % (r["编号"].split("-")[0], r["风格"], r["品名"]),
               font=f(16, True), fill="#2B2622")
        for j, path in enumerate([r["主图路径"], r["特写路径"]]):
            if not os.path.exists(path):
                continue
            im = Image.open(path).convert("RGB")
            im.thumbnail((256, 256), Image.Resampling.LANCZOS)
            px = x + 16 + j * 274
            py = y + 48
            box = Image.new("RGB", (256, 256), "#F7F7F5")
            box.paste(im, ((256 - im.width) // 2, (256 - im.height) // 2))
            sheet.paste(box, (px, py))
            d.text((px, py + 260), "主图" if j == 0 else "纯微距特写", font=f(12), fill="#6E655C")
    sheet.save(OUT)
    print("saved", OUT, "items", len(rows), "size", sheet.size)


if __name__ == "__main__":
    main()
