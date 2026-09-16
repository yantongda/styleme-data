import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:styleme/core/color_extractor.dart';

/// 构造指定尺寸/填充色的 PNG 字节（无损，测试颜色精确）。
Uint8List pngOf(int w, int h, img.Color c) {
  final img.Image im = img.Image(width: w, height: h, numChannels: 3);
  img.fill(im, color: c);
  return img.encodePng(im);
}

/// 浅色背景 + 中央色块图（PNG）。
Uint8List bgWithBlock({
  int w = 80,
  int h = 80,
  img.Color? bg,
  img.Color? block,
  int bx = 20,
  int by = 20,
  int bw = 40,
  int bh = 40,
}) {
  final img.Image im = img.Image(width: w, height: h, numChannels: 3);
  img.fill(im, color: bg ?? img.ColorRgb8(240, 240, 240));
  img.fillRect(
    im,
    x1: bx,
    y1: by,
    x2: bx + bw,
    y2: by + bh,
    color: block ?? img.ColorRgb8(30, 136, 229),
  );
  return img.encodePng(im);
}

void main() {
  group('dominantColorFromImageBytes 主色聚类', () {
    test('纯红图提取为「红色」', () {
      final DominantColor? d =
          dominantColorFromImageBytes(pngOf(64, 64, img.ColorRgb8(229, 57, 53)));
      expect(d, isNotNull);
      expect(d!.name, '红色');
      expect(d.hex, '#E53935');
    });

    test('纯白图提取为「白色」（无前景可排除时回退全图）', () {
      final DominantColor? d =
          dominantColorFromImageBytes(pngOf(64, 64, img.ColorRgb8(255, 255, 255)));
      expect(d, isNotNull);
      expect(d!.name, '白色');
    });

    test('浅色背景 + 中央蓝色块：排除背景取蓝色', () {
      final DominantColor? d =
          dominantColorFromImageBytes(bgWithBlock());
      expect(d, isNotNull);
      expect(d!.name, '蓝色');
      expect(d.hex, '#1E88E5');
    });

    test('真实 JPEG（有损）下仍能排除浅色背景取蓝色', () {
      final img.Image im = img.Image(width: 80, height: 80, numChannels: 3);
      img.fill(im, color: img.ColorRgb8(240, 240, 240));
      img.fillRect(
        im,
        x1: 20,
        y1: 20,
        x2: 60,
        y2: 60,
        color: img.ColorRgb8(30, 136, 229),
      );
      final DominantColor? d =
          dominantColorFromImageBytes(img.encodeJpg(im, quality: 90));
      expect(d, isNotNull);
      expect(d!.name, '蓝色');
    });

    test('深色背景：不排除背景，主色为背景色（藏蓝）', () {
      // 深蓝背景 + 中央红色块：亮度 <128 → 直接全图聚类 → 背景为主色。
      final DominantColor? d = dominantColorFromImageBytes(
        bgWithBlock(bg: img.ColorRgb8(20, 40, 80), block: img.ColorRgb8(200, 50, 50)),
      );
      expect(d, isNotNull);
      expect(d!.name, '藏蓝');
    });

    test('非法字节返回 null（解码失败兜底）', () {
      expect(dominantColorFromImageBytes(Uint8List.fromList(<int>[1, 2, 3])),
          isNull);
    });
  });

  group('nearestColorNameForRgb 最近色映射', () {
    test('标准红 / 蓝 / 黑 / 白命中色板', () {
      expect(nearestColorNameForRgb(229, 57, 53)!.name, '红色');
      expect(nearestColorNameForRgb(30, 136, 229)!.name, '蓝色');
      expect(nearestColorNameForRgb(0, 0, 0)!.name, '黑色');
      expect(nearestColorNameForRgb(255, 255, 255)!.name, '白色');
    });

    test('任意 RGB 总返回一个最近色（20 色全覆盖）', () {
      for (int i = 0; i < 50; i++) {
        final DominantColor? d = nearestColorNameForRgb(
          (i * 37) % 256,
          (i * 91) % 256,
          (i * 17) % 256,
        );
        expect(d, isNotNull);
        expect(d!.name, isNotEmpty);
      }
    });
  });
}
