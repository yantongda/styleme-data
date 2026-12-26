// 商店素材生成（纯 Dart，离线，零网络）：Play 商店规格。
//   产物 1：store_assets/icon_512.png            512x512 应用图标
//   产物 2：store_assets/feature_graphic.png     1024x500 功能宣传图
// 策略：4x/2x 超采样绘制后立方插值缩小，边缘平滑；不渲染文字（无中文字体位图），
//       文案可后续用设计工具叠加（见 store_assets/README.md）。
// 运行：dart run tool/gen_store_assets.dart
import 'dart:io';
import 'dart:math' as math;
import 'package:image/image.dart' as im;

// ---------- 基础工具 ----------

im.Color rgb(int r, int g, int b) => imgColor(r, g, b);
im.Color imgColor(int r, int g, int b) => im.ColorRgb8(r, g, b);

im.Color lerp3(im.Color a, im.Color b, double t) {
  t = t.clamp(0.0, 1.0);
  return imgColor(
    (a.r + (b.r - a.r) * t).round(),
    (a.g + (b.g - a.g) * t).round(),
    (a.b + (b.b - a.b) * t).round(),
  );
}

// 对角（左上->右下）线性渐变
void gradientDiag(im.Image img, im.Color c1, im.Color c2) {
  final int w = img.width, h = img.height;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final double t = (x + y) / (w + h - 2);
      img.setPixel(x, y, lerp3(c1, c2, t));
    }
  }
}

// 垂直渐变
void gradientV(im.Image img, im.Color c1, im.Color c2) {
  final int h = img.height;
  for (int y = 0; y < h; y++) {
    final im.Color c = lerp3(c1, c2, y / (h - 1));
    im.fillRect(img, x1: 0, y1: y, x2: img.width - 1, y2: y, color: c);
  }
}

// 圆角矩形（fillRect 主体 + 4 角圆补；超采样下平滑）
void roundRect(im.Image img, int x, int y, int w, int h, int r, im.Color c) {
  if (r * 2 > w) r = w ~/ 2;
  if (r * 2 > h) r = h ~/ 2;
  im.fillRect(img, x1: x + r, y1: y, x2: x + w - 1 - r, y2: y + h - 1, color: c);
  im.fillRect(img, x1: x, y1: y + r, x2: x + w - 1, y2: y + h - 1 - r, color: c);
  im.fillCircle(img, x: x + r, y: y + r, radius: r, color: c);
  im.fillCircle(img, x: x + w - 1 - r, y: y + r, radius: r, color: c);
  im.fillCircle(img, x: x + r, y: y + h - 1 - r, radius: r, color: c);
  im.fillCircle(img, x: x + w - 1 - r, y: y + h - 1 - r, radius: r, color: c);
}

// 圆头线段：drawLine + 两端圆补
void thickLine(im.Image img, int x1, int y1, int x2, int y2, int t, im.Color c) {
  im.drawLine(img, x1: x1, y1: y1, x2: x2, y2: y2, color: c, thickness: t);
  final int r = t ~/ 2;
  im.fillCircle(img, x: x1, y: y1, radius: r, color: c);
  im.fillCircle(img, x: x2, y: y2, radius: r, color: c);
}

// 衣架：肩横杆 + 两斜杆到底尖 + 竖颈 + 开口钩
void hanger(im.Image img, int cx, int y0, int w, int t, im.Color c,
    {int hookR = 0}) {
  // 肩横杆（两端内收一个线宽，避免超出斜线交点形成尖角）
  thickLine(img, cx - w ~/ 2 + t, y0, cx + w ~/ 2 - t, y0, t, c);
  // 斜杆到底尖
  thickLine(img, cx - w ~/ 2, y0, cx, y0 + w ~/ 3, t, c);
  thickLine(img, cx + w ~/ 2, y0, cx, y0 + w ~/ 3, t, c);
  // 竖颈
  final int neckTop = y0 - (hookR == 0 ? 4 * t : 2 * hookR);
  thickLine(img, cx, neckTop, cx, y0, t, c);
  // 钩：开口朝左下的圆弧
  final int R = hookR == 0 ? 3 * t : hookR;
  final int hx = cx + R ~/ 2, hy = neckTop - R ~/ 2;
  for (int a = 150; a <= 380; a += 2) {
    final double rad = a * math.pi / 180.0;
    final int px = hx + (R * math.cos(rad)).round();
    final int py = hy + (R * math.sin(rad)).round();
    im.fillCircle(img, x: px, y: py, radius: t ~/ 2, color: c);
  }
}

// 盾牌（上矩形 + 下三角收缩），可叠加对勾
void shield(im.Image img, int cx, int cy, int w, int h, im.Color body,
    im.Color mark) {
  final int headH = h * 55 ~/ 100;
  im.fillRect(img, x1: cx - w ~/ 2, y1: cy - h ~/ 2, x2: cx + w ~/ 2, y2: cy - h ~/ 2 + headH - 1, color: body);
  final int triH = h - headH;
  for (int dy = 0; dy < triH; dy++) {
    final int half = (w ~/ 2) * (triH - dy) ~/ triH;
    im.fillRect(img, x1: cx - half, y1: cy - h ~/ 2 + headH + dy, x2: cx + half, y2: cy - h ~/ 2 + headH + dy, color: body);
  }
  // 对勾
  thickLine(img, cx - w ~/ 4, cy - h ~/ 8, cx - w ~/ 12, cy + h ~/ 8, w ~/ 6, mark);
  thickLine(img, cx - w ~/ 12, cy + h ~/ 8, cx + w ~/ 3, cy - h ~/ 4, w ~/ 6, mark);
}

// 闪电（Z 折线三段，中段短横）
void bolt(im.Image img, int cx, int cy, int h, int t, im.Color c) {
  final int w = h * 2 ~/ 5;
  final int x1 = cx + w ~/ 2, y1 = cy - h ~/ 2;
  final int x2 = cx - w ~/ 8, y2 = cy + h ~/ 10;
  final int x3 = cx + w ~/ 6, y3 = cy + h ~/ 10;
  final int x4 = cx - w ~/ 2, y4 = cy + h ~/ 2;
  thickLine(img, x1, y1, x2, y2, t, c);
  thickLine(img, x2, y2, x3, y3, t, c);
  thickLine(img, x3, y3, x4, y4, t, c);
}

// 灰条（文字占位）
void textBar(im.Image img, int x, int y, int w, int h, im.Color c) {
  roundRect(img, x, y, w, h, h ~/ 2, c);
}

// ---------- 1) 应用图标 512 ----------

void buildIcon() {
  const int S = 2048; // 4x 超采样
  final img = im.Image(width: S, height: S);
  gradientDiag(img, imgColor(0x6C, 0x4C, 0xF1), imgColor(0xEE, 0x5A, 0x9A));

  // 大白衣架（居中偏上）
  hanger(img, S ~/ 2, 1150, 1150, 56, imgColor(0xFF, 0xFF, 0xFF), hookR: 150);

  // 右下三张错位圆角色卡（穿搭配色意象）
  roundRect(img, 1440, 1360, 380, 380, 84, imgColor(0xFF, 0xC9, 0x4D));
  roundRect(img, 1320, 1560, 380, 380, 84, imgColor(0xFF, 0x7B, 0xAC));
  roundRect(img, 1560, 1560, 380, 380, 84, imgColor(0x4D, 0xA3, 0xFF));

  final small = im.copyResize(img, width: 512, height: 512,
      interpolation: im.Interpolation.cubic);
  Directory('store_assets').createSync(recursive: true);
  File('store_assets/icon_512.png')
      .writeAsBytesSync(im.encodePng(small));
  stdout.writeln('icon_512.png done');
}

// ---------- 2) 功能宣传图 1024x500 ----------

void buildFeature() {
  const int W = 2048, H = 1000; // 2x 超采样
  final img = im.Image(width: W, height: H);
  gradientV(img, imgColor(0xFF, 0xFF, 0xFF), imgColor(0xF1, 0xED, 0xFB));

  // 背景装饰淡圆
  im.fillCircle(img, x: 1780, y: 140, radius: 320, color: imgColor(0xF3, 0xEE, 0xFC));
  im.fillCircle(img, x: 120, y: 880, radius: 260, color: imgColor(0xFD, 0xEF, 0xF5));
  im.fillCircle(img, x: 1020, y: 60, radius: 140, color: imgColor(0xF0, 0xF6, 0xFE));

  // ---- 左：手机轮廓 + 衣橱网格 ----
  roundRect(img, 210, 120, 380, 800, 64, imgColor(0x2A, 0x24, 0x40)); // 外框
  roundRect(img, 232, 142, 336, 756, 48, imgColor(0xFF, 0xFF, 0xFF)); // 内屏
  // 顶部标题条
  roundRect(img, 264, 178, 272, 34, 17, imgColor(0xD9, 0xD2, 0xEA));
  // 2x2 卡片
  const cardColors = [
    [0xEE, 0x5A, 0x9A], // 粉
    [0x4D, 0xA3, 0xFF], // 蓝
    [0xFF, 0xC9, 0x4D], // 黄
    [0x7B, 0xE0, 0xA8], // 绿
  ];
  for (int i = 0; i < 4; i++) {
    final int gx = 264 + (i % 2) * 150;
    final int gy = 248 + (i ~/ 2) * 200;
    final bool highlight = i == 1;
    if (highlight) {
      roundRect(img, gx - 10, gy - 10, 140 + 20, 180 + 20, 26, imgColor(0x6C, 0x4C, 0xF1));
    }
    roundRect(img, gx, gy, 140, 180, 20, imgColor(0xF7, 0xF5, 0xFC));
    roundRect(img, gx + 10, gy + 10, 120, 112, 14,
        imgColor(cardColors[i][0], cardColors[i][1], cardColors[i][2]));
    roundRect(img, gx + 10, gy + 132, 84, 14, 7, imgColor(0xC9, 0xC4, 0xD8));
    roundRect(img, gx + 10, gy + 154, 56, 12, 6, imgColor(0xE2, 0xDE, 0xEE));
  }
  // 底部小圆点（页面指示）
  im.fillCircle(img, x: 372, y: 856, radius: 10, color: imgColor(0x6C, 0x4C, 0xF1));
  im.fillCircle(img, x: 404, y: 856, radius: 10, color: imgColor(0xE2, 0xDE, 0xEE));
  im.fillCircle(img, x: 436, y: 856, radius: 10, color: imgColor(0xE2, 0xDE, 0xEE));

  // ---- 右：三个卖点徽章 + 文案占位条 ----
  final purple = imgColor(0x6C, 0x4C, 0xF1);
  final pink = imgColor(0xEE, 0x5A, 0x9A);
  final amber = imgColor(0xF5, 0xA6, 0x23);
  final bar = imgColor(0xC9, 0xC4, 0xD8);

  // 徽章 1：本地隐私（盾 + 对勾）
  im.fillCircle(img, x: 900, y: 430, radius: 130, color: purple);
  shield(img, 900, 430, 120, 150, imgColor(0xFF, 0xFF, 0xFF), purple);
  // 徽章 2：离线 AI（闪电）
  im.fillCircle(img, x: 1260, y: 430, radius: 130, color: pink);
  bolt(img, 1260, 430, 150, 30, imgColor(0xFF, 0xFF, 0xFF));
  // 徽章 3：智能衣橱（衣架）
  im.fillCircle(img, x: 1620, y: 430, radius: 130, color: amber);
  hanger(img, 1620, 440, 170, 18, imgColor(0xFF, 0xFF, 0xFF), hookR: 32);

  // 文案占位条（每徽章两行）
  textBar(img, 790, 610, 220, 30, bar);
  textBar(img, 830, 660, 140, 24, imgColor(0xE2, 0xDE, 0xEE));
  textBar(img, 1150, 610, 220, 30, bar);
  textBar(img, 1190, 660, 140, 24, imgColor(0xE2, 0xDE, 0xEE));
  textBar(img, 1510, 610, 220, 30, bar);
  textBar(img, 1550, 660, 140, 24, imgColor(0xE2, 0xDE, 0xEE));

  final small = im.copyResize(img, width: 1024, height: 500,
      interpolation: im.Interpolation.cubic);
  Directory('store_assets').createSync(recursive: true);
  File('store_assets/feature_graphic.png')
      .writeAsBytesSync(im.encodePng(small));
  stdout.writeln('feature_graphic.png done');
}

void main() {
  buildIcon();
  buildFeature();
}
