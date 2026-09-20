#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成上架商店素材：应用图标(1024x1024) + 5 张关键截图(1080x1920)。

输出目录：store_assets/
说明：截图为「设计稿示意（占位）」，正式上架前建议用真机截图替换。

依赖：Pillow（pip install pillow）
运行：python tool/gen_store_assets.py
"""

import math
import os
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "store_assets")
os.makedirs(OUT, exist_ok=True)

FONT_REG = r"C:\Windows\Fonts\msyh.ttc"
FONT_BOLD = r"C:\Windows\Fonts\msyhbd.ttc"

# ---------- 主题色 ----------
BG = (247, 244, 245)
CARD = (255, 255, 255)
TEXT = (58, 46, 51)
SUB = (138, 126, 130)
ROSE = (217, 106, 124)
ROSE_D = (186, 82, 102)
ROSE_L = (243, 217, 222)
PURPLE = (142, 124, 195)
PURPLE_L = (229, 223, 245)
GREEN = (90, 107, 93)
BLUE = (107, 143, 217)
GOLD = (196, 152, 74)


def font(size, bold=False):
    return ImageFont.truetype(FONT_BOLD if bold else FONT_REG, size)


def rounded(draw, box, r, fill=None, outline=None, width=1):
    draw.rounded_rectangle(box, radius=r, fill=fill, outline=outline, width=width)


def vgrad(w, h, top, bottom):
    img = Image.new("RGB", (w, h))
    px = img.load()
    for y in range(h):
        t = y / max(h - 1, 1)
        c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
        for x in range(w):
            px[x, y] = c
    return img


BORDER = (232, 222, 226)  # 扁平卡描边（半透明阴影在 RGBA 底图上会被实心化成硬色块，弃用）


def shirt(draw, cx, top, w=150, color=BLUE):
    """T 恤剪影。"""
    hw = w / 2
    pts = [
        (cx - hw * 0.55, top + 40), (cx - hw * 0.9, top + 80),
        (cx - hw * 0.8, top + 115), (cx - hw * 0.35, top + 90),
        (cx - hw * 0.35, top + 205), (cx + hw * 0.35, top + 205),
        (cx + hw * 0.35, top + 90), (cx + hw * 0.8, top + 115),
        (cx + hw * 0.9, top + 80), (cx + hw * 0.55, top + 40),
    ]
    draw.polygon(pts, fill=color)
    # 领口
    draw.ellipse([cx - 28, top + 30, cx + 28, top + 62], fill=CARD)


def pants(draw, cx, top, w=140, color=GREEN):
    hw = w / 2
    draw.rounded_rectangle(
        [cx - hw * 0.92, top + 20, cx + hw * 0.92, top + 60],
        radius=14, fill=color)
    draw.rounded_rectangle(
        [cx - hw * 0.92, top + 45, cx - 12, top + 220],
        radius=22, fill=color)
    draw.rounded_rectangle(
        [cx + 12, top + 45, cx + hw * 0.92, top + 220],
        radius=22, fill=color)


def dress(draw, cx, top, w=160, color=PURPLE):
    hw = w / 2
    draw.rounded_rectangle(
        [cx - hw * 0.45, top + 30, cx + hw * 0.45, top + 95],
        radius=18, fill=color)
    draw.polygon([
        (cx - hw * 0.45, top + 95), (cx + hw * 0.45, top + 95),
        (cx + hw, top + 230), (cx - hw, top + 230),
    ], fill=color)


def coat(draw, cx, top, w=160, color=ROSE):
    hw = w / 2
    pts = [
        (cx - hw * 0.5, top + 35), (cx - hw, top + 75),
        (cx - hw * 0.82, top + 150), (cx - hw * 0.6, top + 145),
        (cx - hw * 0.6, top + 215), (cx + hw * 0.6, top + 215),
        (cx + hw * 0.6, top + 145), (cx + hw * 0.82, top + 150),
        (cx + hw, top + 75), (cx + hw * 0.5, top + 35),
    ]
    draw.polygon(pts, fill=color)
    draw.line([cx, top + 50, cx, top + 200], fill=CARD, width=8)


def skirt(draw, cx, top, w=150, color=GOLD):
    hw = w / 2
    draw.rounded_rectangle(
        [cx - hw * 0.5, top + 20, cx + hw * 0.5, top + 60],
        radius=12, fill=color)
    draw.polygon([
        (cx - hw * 0.5, top + 55), (cx + hw * 0.5, top + 55),
        (cx + hw * 0.85, top + 190), (cx - hw * 0.85, top + 190),
    ], fill=color)


def status_bar(draw, dark=False):
    """顶部状态栏。"""
    tc = TEXT if not dark else (255, 255, 255)
    draw.text((48, 44), "9:41", font=font(34, True), fill=tc)
    # 信号/电量占位
    draw.rounded_rectangle([918, 52, 1004, 72], radius=10,
                           outline=tc, width=3)
    draw.rounded_rectangle([962, 56, 1000, 68], radius=5, fill=tc)
    draw.ellipse([908, 50, 912, 74], outline=tc, width=2)


def app_bar(draw, title, sub=None):
    draw.text((48, 140), title, font=font(48, True), fill=TEXT)
    if sub:
        draw.text((48, 205), sub, font=font(30), fill=SUB)


def chip(draw, x, y, text, w=200, fill=ROSE_L, tc=ROSE_D, bold=True):
    f = font(28, bold)
    tw = draw.textlength(text, font=f)
    h = 56
    rounded(draw, [x, y, x + w, y + h], 28, fill=fill)
    draw.text((x + (w - tw) / 2, y + 10), text, font=f, fill=tc)
    return y + h


def item_card(draw, x, y, w, h, shape, color, name, meta):
    rounded(draw, [x, y, x + w, y + h], 24, fill=CARD, outline=BORDER, width=2)
    # 图片区（底部留 88px 给两行文字，避免压卡片边缘）
    rounded(draw, [x + 14, y + 14, x + w - 14, y + h - 88], 18,
            fill=(244, 238, 240))
    shape(draw, x + (w - 150) / 2 + 75, y + 40)
    draw.text((x + 20, y + h - 68), name, font=font(28, True), fill=TEXT)
    draw.text((x + 20, y + h - 34), meta, font=font(24), fill=SUB)


# ============ 1. 应用图标 ============
def gen_icon():
    """1024 源图（全出血方形，符合 Play 规范：不预切圆角、不留透明角）+ 512 输出。

    坑位记录（此前 1024「黑圆」的根因）：
    1. RGBA 画布上 ImageDraw 默认**直接替换像素**（半透明 fill 不混合）；
       alpha 混合仅对 RGB 底图 + Draw(img, "RGBA") 生效。半透明像素被查看器
       合成到黑底显示即成「黑圆」。
    2. Play 图标不允许半透明像素 → 光斑改用「不透明亮色椭圆 + 大半径高斯模糊」，
       最终以全不透明 RGBA 保存。
    """
    S = 1024
    # 对角渐变（粉->紫）：小图逐像素计算，再双线性放大（渐变无细节，无损）
    g = Image.new("RGB", (256, 256))
    gp = g.load()
    c0, c1 = (233, 150, 165), (150, 132, 205)
    for y in range(256):
        for x in range(256):
            t = (x + y) / 510.0
            gp[x, y] = tuple(int(c0[i] + (c1[i] - c0[i]) * t) for i in range(3))
    img = g.resize((S, S), Image.BILINEAR)
    # 柔和光斑：不透明亮色 + 高斯模糊（无 alpha 参与）
    d = ImageDraw.Draw(img)
    d.ellipse([90, 60, 520, 490], fill=(246, 196, 204))
    d.ellipse([650, 620, 1000, 970], fill=(186, 172, 222))
    img = img.filter(ImageFilter.GaussianBlur(90))
    draw = ImageDraw.Draw(img)
    # 衣架（白色，居中偏上）
    wcol = (255, 255, 255)
    cx, cy = S // 2, 520
    # 挂钩
    draw.arc([cx - 56, cy - 268, cx + 56, cy - 156], start=180, end=360,
             fill=wcol, width=36)
    draw.line([cx, cy - 212, cx, cy - 120], fill=wcol, width=36)
    # 双肩 + 横杆
    draw.line([(cx, cy - 120), (cx - 250, cy + 80)], fill=wcol, width=44,
              joint="curve")
    draw.line([(cx, cy - 120), (cx + 250, cy + 80)], fill=wcol, width=44,
              joint="curve")
    draw.line([(cx - 250, cy + 80), (cx + 250, cy + 80)], fill=wcol, width=44,
              joint="curve")
    # 右下三色卡（衣物卡片意象：黄/粉/蓝堆叠）
    draw.rounded_rectangle([700, 640, 936, 876], radius=52,
                           fill=(222, 168, 90))
    draw.rounded_rectangle([636, 742, 872, 978], radius=52,
                           fill=(226, 148, 160))
    draw.rounded_rectangle([786, 754, 1006, 974], radius=52,
                           fill=(108, 160, 222))
    out = img.convert("RGBA")  # 全不透明 alpha=255（Play 要求 32-bit PNG）
    out.save(os.path.join(OUT, "icon_1024.png"))
    out.resize((512, 512), Image.LANCZOS).save(os.path.join(OUT, "icon_512.png"))
    print("icon: 1024 + 512 OK (full-bleed, opaque)")


# ============ 1.5 功能图（1024x500 商店详情页横幅） ============
def gen_feature_graphic():
    """正式版功能图：中文文案直接渲染（此前为 dart 版灰条占位）。"""
    W, H = 1024, 500
    g = Image.new("RGB", (256, 128))
    gp = g.load()
    c0, c1 = (252, 246, 248), (236, 231, 247)
    for y in range(128):
        for x in range(256):
            t = x / 255.0 * 0.65 + y / 127.0 * 0.35
            gp[x, y] = tuple(int(c0[i] + (c1[i] - c0[i]) * t) for i in range(3))
    img = g.resize((W, H), Image.BILINEAR).convert("RGBA")
    draw = ImageDraw.Draw(img, "RGBA")
    # 装饰大圆（半透明，混合模式开启后为淡色）
    draw.ellipse([620, -190, 1180, 370], fill=(224, 216, 243, 110))
    draw.ellipse([-120, 330, 190, 640], fill=(246, 221, 227, 120))
    draw.ellipse([330, 410, 430, 510], fill=(240, 228, 240, 100))
    # 手机示意（左）
    draw.rounded_rectangle([92, 56, 340, 464], radius=40, fill=(45, 42, 66))
    draw.rounded_rectangle([104, 68, 328, 452], radius=30, fill=(255, 255, 255))
    # 屏内：2x2 衣物色卡 + 文字条
    sq = [(118, 92, 210, 184, (233, 116, 139)), (222, 92, 314, 184, (120, 160, 224)),
          (118, 214, 210, 306, (222, 166, 90)), (222, 214, 314, 306, (120, 190, 150))]
    for x0, y0, x1, y1, c in sq:
        draw.rounded_rectangle([x0, y0, x1, y1], radius=16, fill=c)
        draw.rounded_rectangle([x0, y1 + 12, x1 - 26, y1 + 22], radius=5,
                               fill=(226, 220, 224))
    draw.rounded_rectangle([104, 400, 328, 412], radius=6, fill=(238, 232, 236))
    # 标题区（右上）
    draw.text((392, 44), "StyleMe 智能衣橱", font=font(48, True), fill=(74, 68, 88))
    draw.text((394, 110), "AI 穿搭助手 · 全离线运行", font=font(25), fill=(150, 142, 158))
    # 三个卖点行：圆徽章（图标）+ 主词 + 副词
    rows = [
        ((142, 124, 195), "shield", "隐私安全", "数据不出设备 · 无账号 · 无上传"),
        ((222, 96, 140), "bolt", "离线 AI", "拍照分类 · 智能搭配 · 语音整理"),
        ((222, 150, 60), "hanger", "智能衣橱", "位置指引 · 洗护提醒 · 试衣镜"),
    ]
    y = 176
    for c, icon, main, sub in rows:
        draw.ellipse([392, y, 476, y + 84], fill=c)
        icx, icy = 434, y + 42
        wc = (255, 255, 255)
        if icon == "shield":
            draw.polygon([(icx - 26, icy - 26), (icx + 26, icy - 26),
                          (icx + 26, icy + 6), (icx, icy + 30),
                          (icx - 26, icy + 6)], fill=wc)
            draw.line([(icx - 12, icy - 2), (icx - 3, icy + 8), (icx + 14, icy - 12)],
                      fill=c, width=7, joint="curve")
        elif icon == "bolt":
            draw.polygon([(icx + 6, icy - 28), (icx - 18, icy + 4),
                          (icx - 2, icy + 4), (icx - 8, icy + 28),
                          (icx + 18, icy - 6), (icx + 2, icy - 6)], fill=wc)
        else:  # hanger
            draw.arc([icx - 16, icy - 30, icx + 16, icy - 2], start=180, end=360,
                     fill=wc, width=7)
            draw.line([icx, icy - 16, icx, icy - 6], fill=wc, width=7)
            draw.line([(icx, icy - 6), (icx - 24, icy + 12)], fill=wc, width=8)
            draw.line([(icx, icy - 6), (icx + 24, icy + 12)], fill=wc, width=8)
            draw.line([(icx - 24, icy + 12), (icx + 24, icy + 12)], fill=wc, width=8)
        draw.text((508, y + 6), main, font=font(34, True), fill=(64, 58, 78))
        draw.text((508, y + 50), sub, font=font(23), fill=(140, 132, 148))
        y += 108
    img.convert("RGB").save(os.path.join(OUT, "feature_graphic.png"))
    print("feature_graphic OK (1024x500, 文字已渲染)")


# ============ 2. 截图通用 ============
W, H = 1080, 1920


def new_screen():
    img = Image.new("RGBA", (W, H), BG + (255,))
    draw = ImageDraw.Draw(img)
    status_bar(draw)
    return img, draw


def bottom_nav(draw, active=0):
    y = 1810
    draw.rounded_rectangle([0, y, W, H], radius=0, fill=(255, 255, 255))
    draw.line([0, y, W, y], fill=(232, 222, 226), width=2)
    items = ["衣橱", "搭配", "整理", "我的"]
    for i, t in enumerate(items):
        x = 40 + i * 260
        tc = ROSE_D if i == active else SUB
        draw.text((x + 90, y + 34), t, font=font(30, i == active), fill=tc)
        if i == active:
            draw.rounded_rectangle([x + 74, y + 14, x + 158, y + 16],
                                   radius=2, fill=ROSE)


# ---------- 截图 1：衣橱首页 ----------
def s1_wardrobe():
    img, draw = new_screen()
    app_bar(draw, "StyleMe 衣橱", "晚上好，今天也好好搭配吧")
    # 统计 chips
    stats = [("共 32 件", ROSE_L, ROSE_D), ("今日已穿 3", PURPLE_L, PURPLE),
             ("待整理 2", (240, 232, 214), GOLD)]
    x = 48
    for t, bgc, tc in stats:
        f = font(28, True)
        tw = draw.textlength(t, font=f)
        w = tw + 56
        rounded(draw, [x, 272, x + w, 328], 28, fill=bgc)
        draw.text((x + 28, 282), t, font=f, fill=tc)
        x += w + 20
    draw.text((48, 380), "我的单品", font=font(36, True), fill=TEXT)
    # 4 张卡片（2x2；原 6 张第三行越界出画布）
    cards = [
        (shirt, BLUE, "蓝色条纹衬衫", "衣柜 · 中层"),
        (pants, GREEN, "深色牛仔裤", "衣柜 · 抽屉"),
        (dress, PURPLE, "碎花连衣裙", "衣柜 · 挂区"),
        (coat, ROSE, "米色风衣", "衣柜 · 挂区"),
    ]
    cw, ch, gx, gy = 486, 610, 28, 40
    for i, (shape, color, name, meta) in enumerate(cards):
        cx = 48 + (i % 2) * (cw + gx)
        cy = 440 + (i // 2) * (ch + gy)
        item_card(draw, cx, cy, cw, ch, shape, color, name, meta)
    bottom_nav(draw, 0)
    # 悬浮按钮（画在 nav 之后避免被遮挡；「+」两笔居中）
    fb = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    fd = ImageDraw.Draw(fb)
    fd.ellipse([852, 1656, 1012, 1816], fill=(217, 106, 124, 255))
    fd.rounded_rectangle([896, 1720, 968, 1752], radius=16,
                         fill=(255, 255, 255, 255))
    fd.rounded_rectangle([916, 1700, 948, 1772], radius=16,
                         fill=(255, 255, 255, 255))
    img.paste(fb, (0, 0), fb)
    img.convert("RGB").save(os.path.join(OUT, "screenshot_1_wardrobe_home.png"))
    print("s1 OK")


# ---------- 截图 2：组合预览 ----------
def s2_outfit():
    img, draw = new_screen()
    app_bar(draw, "组合预览", "AI 智能搭配 · 通勤简约风")
    # 大卡片
    bx, by, bw, bh = 48, 290, 984, 760
    rounded(draw, [bx, by, bx + bw, by + bh], 32, fill=CARD, outline=BORDER,
            width=2)
    rounded(draw, [bx + 24, by + 24, bx + bw - 24, by + 420], 24,
            fill=(244, 238, 240))
    shirt(draw, 380, by + 90)
    pants(draw, 720, by + 110)
    draw.text((bx + 24, by + 470), "白色衬衫 + 深色牛仔裤", font=font(32, True),
              fill=TEXT)
    draw.text((bx + 24, by + 522), "通勤 · 简约 · 色彩协调 · 舒适", font=font(28),
              fill=SUB)
    rounded(draw, [bx + 24, by + 596, bx + 470, by + 676], 40,
            fill=ROSE)
    draw.text((bx + 130, by + 616), "保存搭配", font=font(30, True),
              fill=(255, 255, 255))
    rounded(draw, [bx + 500, by + 596, bx + bw - 24, by + 676], 40,
            outline=ROSE, width=3)
    draw.text((bx + 610, by + 616), "换一套", font=font(30, True), fill=ROSE_D)
    # 更多搭配
    draw.text((48, 1100), "更多搭配", font=font(36, True), fill=TEXT)
    for i, (shape, color) in enumerate([(shirt, PURPLE), (dress, ROSE),
                                        (coat, BLUE)]):
        x = 48 + i * 336
        rounded(draw, [x, 1164, x + 300, 1544], 24, fill=CARD, outline=BORDER,
                width=2)
        rounded(draw, [x + 14, 1178, x + 286, 1466], 18, fill=(244, 238, 240))
        shape(draw, x + 150, 1210)
        draw.text((x + 14, 1482), f"搭配 {i + 1}", font=font(26, True), fill=TEXT)
    bottom_nav(draw, 1)
    img.convert("RGB").save(os.path.join(OUT, "screenshot_2_outfit_preview.png"))
    print("s2 OK")


# ---------- 截图 3：单品详情 ----------
def s3_detail():
    img, draw = new_screen()
    app_bar(draw, "单品详情")
    # 大图卡
    bx, by, bw, bh = 48, 270, 984, 640
    rounded(draw, [bx, by, bx + bw, by + bh], 32, fill=CARD, outline=BORDER,
            width=2)
    rounded(draw, [bx + 24, by + 24, bx + bw - 24, by + bh - 24], 24,
            fill=(244, 238, 240))
    shirt(draw, 540, by + 150, w=200, color=(255, 255, 255))
    draw.text((48, 960), "白色棉质衬衫", font=font(44, True), fill=TEXT)
    draw.text((48, 1022), "四季 · 通勤", font=font(30), fill=SUB)
    # 信息行
    rows = [("位置", "衣柜 · 中层"), ("状态", "干净"), ("最近穿着", "08-20"),
            ("颜色", "白色"), ("季节", "四季通用")]
    ry = 1120
    for k, v in rows:
        rounded(draw, [48, ry, 1032, ry + 96], 20, fill=CARD)
        draw.text((80, ry + 22), k, font=font(30), fill=SUB)
        draw.text((600, ry + 22), v, font=font(30, True), fill=TEXT)
        ry += 112
    # 按钮
    rounded(draw, [48, 1720, 520, 1800], 40, fill=ROSE)
    draw.text((168, 1740), "编辑信息", font=font(30, True), fill=(255, 255, 255))
    rounded(draw, [552, 1720, 1032, 1800], 40, outline=ROSE, width=3)
    draw.text((672, 1740), "去整理", font=font(30, True), fill=ROSE_D)
    img.convert("RGB").save(os.path.join(OUT, "screenshot_3_item_detail.png"))
    print("s3 OK")


# ---------- 截图 4：语音整理 ----------
def s4_voice():
    img, draw = new_screen()
    app_bar(draw, "语音整理", "说一句话，完成衣橱整理")
    # 波形
    bars = [34, 70, 46, 92, 58, 110, 66, 96, 52, 84, 60, 102, 48, 78, 38, 64,
            30, 56, 88, 44]
    bw = 22
    x0 = 48
    for i, h in enumerate(bars):
        hh = int(h * 1.6)
        y = 430 + (160 - hh) // 2
        rounded(draw, [x0 + i * 52, y, x0 + i * 52 + bw, y + hh], 11,
                fill=(219, 202, 212))  # 淡灰粉：浅底上可见（原纯白不可见）
        if i % 4 == 0:
            rounded(draw, [x0 + i * 52, y, x0 + i * 52 + bw, y + hh], 11,
                    fill=PURPLE)
    draw.text((48, 640), "正在聆听…", font=font(34, True), fill=ROSE_D)
    # 示例气泡
    bx, by = 48, 720
    example = "请说：把蓝色衬衫放到衣柜中层"
    rounded(draw, [bx, by, bx + 760, by + 120], 28, fill=PURPLE_L)
    draw.text((bx + 36, by + 30), example, font=font(30), fill=PURPLE)
    # 麦克风按钮
    mx, my = 540, 1050
    rounded(draw, [mx - 190, my - 190, mx + 190, my + 190], 190, fill=ROSE)
    draw.ellipse([mx - 150, my - 150, mx + 150, my + 150],
                 outline=(255, 255, 255, 200), width=6)
    draw.rounded_rectangle([mx - 36, my - 78, mx + 36, my + 18], radius=36,
                           fill=(255, 255, 255))
    draw.rounded_rectangle([mx - 60, my - 10, mx + 60, my + 34], radius=30,
                           fill=(255, 255, 255))
    draw.text((468, 1290), "按住说话", font=font(32, True), fill=SUB)
    # 最近指令
    draw.text((48, 1400), "最近指令", font=font(32, True), fill=TEXT)
    cmds = ["把牛仔裤放到衣柜", "衬衫洗好了", "蓝色卫衣先放飘窗"]
    cy = 1470
    for c in cmds:
        rounded(draw, [48, cy, 1032, cy + 88], 22, fill=CARD)
        draw.text((80, cy + 20), c, font=font(28), fill=TEXT)
        cy += 104
    bottom_nav(draw, 2)
    img.convert("RGB").save(os.path.join(OUT, "screenshot_4_voice_organize.png"))
    print("s4 OK")


# ---------- 截图 5：电商推荐设置 ----------
def s5_ecommerce():
    img, draw = new_screen()
    app_bar(draw, "设置")
    # 电商推荐卡片
    bx, by, bw = 48, 280, 984
    rounded(draw, [bx, by, bx + bw, by + 190], 28, fill=CARD)
    draw.text((bx + 28, by + 30), "电商推荐", font=font(34, True), fill=TEXT)
    draw.text((bx + 28, by + 92), "下载商品并匿名统计展示/点击", font=font(26),
              fill=SUB)
    # 开关
    sx, sy = bx + bw - 150, by + 40
    rounded(draw, [sx, sy, sx + 116, sy + 66], 33, fill=ROSE)
    draw.ellipse([sx + 62, sy + 6, sx + 110, sy + 60], fill=(255, 255, 255))
    # 隐私说明
    py = by + 220
    rounded(draw, [bx, py, bx + bw, py + 210], 28, fill=(253, 241, 243))
    draw.text((bx + 28, py + 24), "隐私说明", font=font(28, True), fill=ROSE_D)
    lines = ["电商推荐会匿名统计商品展示和点击数据，", "用于优化推荐和结算广告费。",
             "数据不包含任何个人身份信息，", "可随时在设置中关闭。"]
    yy = py + 74
    for ln in lines:
        draw.text((bx + 28, yy), ln, font=font(25), fill=(120, 90, 96))
        yy += 36
    # 偏好
    ty = py + 250
    draw.text((48, ty), "偏好设置", font=font(32, True), fill=TEXT)
    brands = ["优衣库", "ZARA", "无印良品", "太平鸟"]
    x = 48
    for b in brands:
        f = font(27)
        tw = draw.textlength(b, font=f)
        w = tw + 52
        rounded(draw, [x, ty + 60, x + w, ty + 116], 28, fill=PURPLE_L)
        draw.text((x + 26, ty + 68), b, font=f, fill=PURPLE)
        x += w + 18
    cats = ["T 恤", "牛仔裤", "连衣裙", "衬衫", "卫衣"]
    x = 48
    for c in cats:
        f = font(27)
        tw = draw.textlength(c, font=f)
        w = tw + 52
        rounded(draw, [x, ty + 136, x + w, ty + 192], 28, fill=ROSE_L)
        draw.text((x + 26, ty + 144), c, font=f, fill=ROSE_D)
        x += w + 18
    # 数据管理
    dy = ty + 250
    draw.text((48, dy), "数据管理", font=font(32, True), fill=TEXT)
    rows = [("清除商品数据", "已下载 0 件商品"), ("清除统计记录", "未上报事件 0 条"),
            ("恢复默认设置", "品牌与品类偏好回到初始")]
    ry = dy + 60
    for t, s in rows:
        rounded(draw, [48, ry, 1032, ry + 96], 20, fill=CARD)
        draw.text((80, ry + 14), t, font=font(28, True), fill=TEXT)
        draw.text((80, ry + 52), s, font=font(24), fill=SUB)
        draw.text((940, ry + 28), "›", font=font(40), fill=SUB)
        ry += 112
    img.convert("RGB").save(os.path.join(OUT, "screenshot_5_ecommerce_settings.png"))
    print("s5 OK")


if __name__ == "__main__":
    gen_icon()
    gen_feature_graphic()
    s1_wardrobe()
    s2_outfit()
    s3_detail()
    s4_voice()
    s5_ecommerce()
    print("ALL DONE ->", OUT)
