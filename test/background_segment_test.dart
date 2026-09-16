import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:styleme/core/background_segment.dart';

img.Image _solid(int w, int h, img.Color c) {
  final img.Image im = img.Image(width: w, height: h, numChannels: 3);
  img.fill(im, color: c);
  return im;
}

void main() {
  test('浅灰背景 + 中央色块：背景置白、前景保留', () {
    // 80x80：浅灰背景 (230,230,230)，中央 40x40 红色块。
    final img.Image im = _solid(80, 80, img.ColorRgb8(230, 230, 230));
    img.fillRect(
      im,
      x1: 20,
      y1: 20,
      x2: 60,
      y2: 60,
      color: img.ColorRgb8(200, 50, 50),
    );

    final img.Image out = removeLightBackground(im);

    // 背景像素（四角）被置为纯白。
    final img.Pixel corner = out.getPixel(2, 2);
    expect(corner.r, 255);
    expect(corner.g, 255);
    expect(corner.b, 255);
    // 前景（中心）红色保留。
    final img.Pixel center = out.getPixel(40, 40);
    expect(center.r, greaterThan(150));
    expect(center.b, lessThan(100));
  });

  test('深色背景：判定不适用，原样返回', () {
    final img.Image im = _solid(60, 60, img.ColorRgb8(40, 40, 40));
    final img.Image out = removeLightBackground(im);
    final img.Pixel px = out.getPixel(30, 30);
    // 未做任何修改。
    expect(px.r, 40);
    expect(px.g, 40);
    expect(px.b, 40);
  });

  test('白底 + 深色前景：背景保持白、前景保留', () {
    final img.Image im = _solid(60, 60, img.ColorRgb8(255, 255, 255));
    img.fillRect(
      im,
      x1: 10,
      y1: 10,
      x2: 50,
      y2: 50,
      color: img.ColorRgb8(20, 20, 20),
    );
    final img.Image out = removeLightBackground(im);
    expect(out.getPixel(2, 2).r, 255);
    expect(out.getPixel(30, 30).r, 20);
  });

  test('默认阈值常量：60（浅色背景色差分割约定）', () {
    expect(BackgroundSegmenter.kBackgroundDiffThreshold, 60);
    expect(BackgroundSegmenter.kMinBackgroundBrightness, 128);
  });
}
