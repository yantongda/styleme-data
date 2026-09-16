/// 纯本地抠图 + 归一化工具（拍照转标准素材）。
///
/// 2026-08-21：以「Flutter 高级工程师 + 图像处理工程师」身份实现。
/// 全部在设备本地完成，零网络请求，符合隐私红线。
///
/// 典型流程：
/// 1. [removeBackground] 用四角背景色做色差抠图，得到带透明通道的图；
/// 2. [normalizeClothing] 按透明像素裁剪出主体，等比缩放到 200px 长边，
///    居中放置到正方形透明画布，输出 PNG 字节流。
///
/// 如需在 Flutter Widget 中渲染，用 [bytesToUiImage] / [imageToUiImage]
/// 将字节流或 [img.Image] 转为 [ui.Image]。
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// 归一化后主体的目标长边像素（[normalizeClothing] 默认值）。
const int kNormalizeTargetLongEdge = 200;

/// 四角取样块边长（用于估算背景色），随图大小自适应。
const int kBackgroundSampleSize = 8;

/// 将任意通道数的图片转为 4 通道（RGBA）副本，不修改原图。
///
/// 若原图已是 4 通道，仅返回其副本；否则新建透明 RGBA 画布并把原图
/// 以 alpha 混合绘制上去（原 RGB 像素视为不透明）。
img.Image _toRgba(img.Image src) {
  if (src.numChannels >= 4) return img.Image.from(src);
  final img.Image dst = img.Image(
    width: src.width,
    height: src.height,
    numChannels: 4,
  );
  img.fill(dst, color: img.ColorRgba8(0, 0, 0, 0));
  img.compositeImage(dst, src);
  return dst;
}

/// 取四角边缘像素的平均 RGB 作为背景色。
({int r, int g, int b}) _sampleBackgroundColor(img.Image image) {
  final int s = math.min(
    kBackgroundSampleSize,
    math.max(1, math.min(image.width, image.height) ~/ 4),
  );
  int r = 0;
  int g = 0;
  int b = 0;
  int count = 0;
  final List<(int, int)> corners = <(int, int)>[
    (0, 0),
    (image.width - s, 0),
    (0, image.height - s),
    (image.width - s, image.height - s),
  ];
  for (final (int cx, int cy) in corners) {
    for (int dy = 0; dy < s; dy++) {
      for (int dx = 0; dx < s; dx++) {
        final img.Pixel p = image.getPixel(cx + dx, cy + dy);
        r += p.r.toInt();
        g += p.g.toInt();
        b += p.b.toInt();
        count++;
      }
    }
  }
  return (
    r: (r / count).round(),
    g: (g / count).round(),
    b: (b / count).round(),
  );
}

/// 纯本地色差抠图。
///
/// 取图片四角边缘像素平均色作为背景色，遍历全图计算每个像素与背景色的
/// RGB 欧氏距离，小于 [tolerance] 的像素设为完全透明（a = 0）。
///
/// 返回新的 RGBA 图片，**不会修改**入参 [src]。
///
/// 注意：这是轻量色差法，对「与背景同色」的主体（如白衬衫置于白墙）会
/// 误删。复杂场景建议改用 [core/background_segment.dart] 的边缘法。
img.Image removeBackground(img.Image src, {int tolerance = 30}) {
  final img.Image image = _toRgba(src);
  final ({int r, int g, int b}) bg = _sampleBackgroundColor(image);

  for (int y = 0; y < image.height; y++) {
    for (int x = 0; x < image.width; x++) {
      final img.Pixel p = image.getPixel(x, y);
      final int dr = (p.r.toInt() - bg.r);
      final int dg = (p.g.toInt() - bg.g);
      final int db = (p.b.toInt() - bg.b);
      final double dist = math.sqrt(
        dr * dr + dg * dg + db * db,
      );
      if (dist < tolerance) {
        image.setPixelRgba(x, y, 0, 0, 0, 0);
      }
    }
  }
  return image;
}

/// 按透明像素裁剪主体并居中归一化到正方形透明画布。
///
/// 流程：
/// 1. 找到非透明像素的最小包围盒并裁剪；
/// 2. 将长边等比缩放到 [targetLongEdge]（默认 200px），短边等比缩放；
/// 3. 居中放置到 [canvasSize] × [canvasSize] 的透明正方形画布。
///
/// 返回 PNG 字节流（[Uint8List]）。若图中无任何非透明像素（全透明），
/// 返回一张空透明画布。
///
/// 入参 [src] 通常先经 [removeBackground] 处理；若本身无透明通道，
/// 则整体视为主体（包围盒为整图）。
Uint8List normalizeClothing(
  img.Image src, {
  int canvasSize = 300,
  int targetLongEdge = kNormalizeTargetLongEdge,
}) {
  final img.Image image = _toRgba(src);

  // 1) 非透明像素最小包围盒。
  int minX = image.width;
  int minY = image.height;
  int maxX = -1;
  int maxY = -1;
  for (int y = 0; y < image.height; y++) {
    for (int x = 0; x < image.width; x++) {
      if (image.getPixel(x, y).a.toInt() > 0) {
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
      }
    }
  }

  img.Image canvas = img.Image(
    width: canvasSize,
    height: canvasSize,
    numChannels: 4,
  );
  img.fill(canvas, color: img.ColorRgba8(0, 0, 0, 0));

  // 全透明：直接返回空画布。
  if (maxX < 0) return img.encodePng(canvas);

  final int cropW = maxX - minX + 1;
  final int cropH = maxY - minY + 1;
  final img.Image cropped = img.copyCrop(
    image,
    x: minX,
    y: minY,
    width: cropW,
    height: cropH,
  );

  // 2) 长边缩放。
  final int longEdge = math.max(cropW, cropH);
  final double scale = targetLongEdge / longEdge;
  final int nw = math.max(1, (cropW * scale).round());
  final int nh = math.max(1, (cropH * scale).round());
  final img.Image resized = img.copyResize(cropped, width: nw, height: nh);

  // 3) 居中放置。
  final int ox = ((canvasSize - nw) / 2).round();
  final int oy = ((canvasSize - nh) / 2).round();
  img.compositeImage(canvas, resized, dstX: ox, dstY: oy);

  return img.encodePng(canvas);
}

/// 将 [img.Image] 编码为 PNG 字节流。
Uint8List imageToPng(img.Image image) => img.encodePng(image);

/// 将 PNG 字节流解码为 Flutter [ui.Image]（用于 Image.memory / Canvas 绘制）。
///
/// 注意：当前 Flutter 的 [ui.decodeImageFromList] 为回调式（返回 void），
/// 这里封装为 [Future] 以便 `await`。
Future<ui.Image> bytesToUiImage(Uint8List bytes) {
  final Completer<ui.Image> completer = Completer<ui.Image>();
  ui.decodeImageFromList(bytes, (ui.Image result) {
    completer.complete(result);
  });
  return completer.future;
}

/// 将 [img.Image] 直接转为 Flutter [ui.Image]（编码为 PNG 后再解码）。
Future<ui.Image> imageToUiImage(img.Image image) =>
    bytesToUiImage(img.encodePng(image));
