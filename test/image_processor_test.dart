import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:styleme/utils/image_processor.dart';

/// 构造一张合成图：浅灰背景 + 中心红色方块（模拟「主体在纯色背景前」）。
img.Image _makeSubjectOnBackground() {
  final img.Image im = img.Image(width: 100, height: 100, numChannels: 4);
  img.fill(im, color: img.ColorRgba8(240, 240, 240, 255));
  img.fillRect(
    im,
    x1: 35,
    y1: 35,
    x2: 65,
    y2: 65,
    color: img.ColorRgba8(200, 30, 30, 255),
  );
  return im;
}

/// 构造一张全同色图（无主体）。
img.Image _makeUniform() {
  final img.Image im = img.Image(width: 40, height: 40, numChannels: 4);
  img.fill(im, color: img.ColorRgba8(240, 240, 240, 255));
  return im;
}

void main() {
  group('removeBackground', () {
    test('四角背景被抠除（透明），中心主体保留（不透明）', () {
      final img.Image src = _makeSubjectOnBackground();
      final img.Image out = removeBackground(src, tolerance: 30);

      // 输出为 4 通道。
      expect(out.numChannels, 4);

      // 四角透明。
      expect(out.getPixel(0, 0).a.toInt(), 0);
      expect(out.getPixel(99, 99).a.toInt(), 0);

      // 中心主体不透明且仍为红色。
      final img.Pixel center = out.getPixel(50, 50);
      expect(center.a.toInt(), 255);
      expect(center.r.toInt(), greaterThan(150));
    });

    test('不修改入参（返回新图）', () {
      final img.Image src = _makeSubjectOnBackground();
      removeBackground(src, tolerance: 30);
      // 入参中心仍为原红色、不透明。
      final img.Pixel center = src.getPixel(50, 50);
      expect(center.a.toInt(), 255);
      expect(center.r.toInt(), 200);
    });

    test('纯 RGB 入参也能正常转为 RGBA 并抠图', () {
      final img.Image rgb = img.Image(width: 50, height: 50, numChannels: 3);
      img.fill(rgb, color: img.ColorRgba8(240, 240, 240, 255));
      final img.Image out = removeBackground(rgb, tolerance: 20);
      expect(out.numChannels, 4);
      expect(out.getPixel(0, 0).a.toInt(), 0);
    });

    test('全同色图：全部变透明', () {
      final img.Image src = _makeUniform();
      final img.Image out = removeBackground(src, tolerance: 30);
      for (int y = 0; y < out.height; y += 5) {
        for (int x = 0; x < out.width; x += 5) {
          expect(out.getPixel(x, y).a.toInt(), 0);
        }
      }
    });
  });

  group('normalizeClothing', () {
    test('裁剪主体、长边缩放至 200 并居中到 300 透明画布', () {
      final img.Image removed = removeBackground(
        _makeSubjectOnBackground(),
        tolerance: 30,
      );
      final Uint8List bytes = normalizeClothing(removed, canvasSize: 300);

      final img.Image? decoded = img.decodeImage(bytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 300);
      expect(decoded.height, 300);

      // 画布四角透明（主体居中，不应贴边）。
      expect(decoded.getPixel(0, 0).a.toInt(), 0);
      expect(decoded.getPixel(299, 299).a.toInt(), 0);

      // 画布中心为不透明主体像素。
      expect(decoded.getPixel(150, 150).a.toInt(), 255);
    });

    test('长边按 targetLongEdge 等比缩放', () {
      // 宽 > 高的主体（横条），长边应缩放到 200。
      final img.Image im = img.Image(width: 100, height: 60, numChannels: 4);
      img.fill(im, color: img.ColorRgba8(240, 240, 240, 255));
      img.fillRect(
        im,
        x1: 0,
        y1: 20,
        x2: 99,
        y2: 39,
        color: img.ColorRgba8(10, 120, 200, 255),
      );
      final img.Image removed = removeBackground(im, tolerance: 30);
      final img.Image? decoded =
          img.decodeImage(normalizeClothing(removed, canvasSize: 300));
      expect(decoded, isNotNull);

      // 找到包围盒尺寸：竖边应等比为 (60/100)*200 = 120。
      int minY = 300, maxY = -1;
      for (int y = 0; y < 300; y++) {
        for (int x = 0; x < 300; x++) {
          if (decoded!.getPixel(x, y).a.toInt() > 0) {
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
          }
        }
      }
      // 允许 ±1 取整误差。
      expect((maxY - minY + 1) - 120, lessThanOrEqualTo(1));
    });

    test('全透明输入返回空透明画布', () {
      final img.Image empty =
          img.Image(width: 20, height: 20, numChannels: 4);
      final img.Image? decoded =
          img.decodeImage(normalizeClothing(empty, canvasSize: 300));
      expect(decoded, isNotNull);
      expect(decoded!.width, 300);
      expect(decoded.getPixel(150, 150).a.toInt(), 0);
    });
  });

  group('字节流 / ui.Image 转换', () {
    test('imageToPng 返回非空 PNG 字节', () {
      final Uint8List png = imageToPng(_makeUniform());
      expect(png.length, greaterThan(0));
      expect(png[0], 0x89); // PNG 文件头签名。
      expect(png[1], 0x50);
    });

    test('bytesToUiImage 可将 PNG 字节解码为 ui.Image', () async {
      final img.Image removed = removeBackground(
        _makeSubjectOnBackground(),
        tolerance: 30,
      );
      final Uint8List bytes = normalizeClothing(removed, canvasSize: 300);
      final ui.Image image = await bytesToUiImage(bytes);
      expect(image.width, 300);
      expect(image.height, 300);
      image.dispose();
    });
  });
}
