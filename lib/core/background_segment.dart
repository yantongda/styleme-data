import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'constants.dart';

/// 基于**浅色背景色差分割**的实物图标准化（替代未集成的 DeepLabV3 分割）。
///
/// 原理（全部本地、isolate 执行、零网络）：
/// 1. 估计背景色：取图像**四边缘内缩 4% 带状区域**像素的中位数作为背景色；
/// 2. 若背景亮度 < 128（深色背景），判定不适用（约定浅色背景），返回原图；
/// 3. 逐像素计算与背景色的 RGB 欧氏距离，超过 [kBackgroundDiffThreshold] 的
///    像素视为前景（衣物）保留，否则置为**纯白**（标准化白底）。
///
/// 输出白底标准化图后，可供 2D 贴图合成 / 缩略图使用，去除拍摄背景干扰。
/// 未来接入 DeepLabV3 TFLite 后，本类作为 fallback 保留。
class BackgroundSegmenter {
  BackgroundSegmenter._();

  static final BackgroundSegmenter instance = BackgroundSegmenter._();

  /// 前景/背景判定色差阈值（RGB 欧氏距离）。
  static const double kBackgroundDiffThreshold = 60;

  /// 深色背景判定亮度阈值（背景亮度 < 该值判定不适用）。
  static const int kMinBackgroundBrightness = 128;

  /// 边缘采样带状宽度比例（相对短边）。
  static const double _kEdgeBandRatio = 0.04;

  /// 从图片字节执行色差分割（**后台 isolate 执行，不阻塞 UI**）。
  ///
  /// 返回处理后的白底图像；解码失败或深色背景（不适用）返回 null。
  Future<img.Image?> segmentFromBytes(Uint8List bytes) async {
    return compute<Uint8List, img.Image?>(
      removeLightBackgroundFromBytes,
      bytes,
    );
  }

  /// 将实物图标准化为白底 JPEG 并落盘到沙盒 [kWardrobeImagesDir]。
  ///
  /// 返回新文件路径；深色背景不适用或处理失败返回 null（调用方沿用原图）。
  Future<File?> standardizeToFile(File source) async {
    final Uint8List bytes = await source.readAsBytes();
    final img.Image? processed =
        await compute<Uint8List, img.Image?>(_segmentInIsolate, bytes);
    if (processed == null) return null;
    try {
      final Directory base = await getApplicationDocumentsDirectory();
      final Directory dir = Directory(p.join(base.path, kWardrobeImagesDir));
      if (!await dir.exists()) await dir.create(recursive: true);
      final File out = File(p.join(dir.path, 'seg_${DateTime.now().millisecondsSinceEpoch}.jpg'));
      out.writeAsBytesSync(img.encodeJpg(processed, quality: 85));
      return out;
    } catch (_) {
      return null;
    }
  }
}

/// isolate 内：色差分割（顶层静态，可跨 isolate 发送）。
///
/// 返回白底图像；解码失败或深色背景返回 null。
img.Image? removeLightBackgroundFromBytes(Uint8List bytes) {
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    return null; // 解码异常（非法字节等）视为不适用。
  }
  if (decoded == null) return null;
  return removeLightBackground(decoded);
}

/// isolate 内：对已解码图像执行色差分割（供 compute 使用）。
img.Image? _segmentInIsolate(Uint8List bytes) {
  return removeLightBackgroundFromBytes(bytes);
}

/// 纯函数：对已解码图像执行浅色背景色差分割。
///
/// - 背景色 = 四边缘带状区域中位 RGB；
/// - 背景过暗（< [BackgroundSegmenter.kMinBackgroundBrightness]）→ 返回原图；
/// - 前景像素保留原色，背景像素置为纯白 (255,255,255)。
///
/// 该纯函数便于单元测试（直接构造 [img.Image] 验证）。
img.Image removeLightBackground(
  img.Image src, {
  double threshold = BackgroundSegmenter.kBackgroundDiffThreshold,
}) {
  final (int br, int bg, int bb, int brightness) = _estimateBackground(src);
  if (brightness < BackgroundSegmenter.kMinBackgroundBrightness) {
    return src; // 深色背景，不适用，原样返回。
  }

  final img.Image out = img.Image.from(src);
  for (int y = 0; y < src.height; y++) {
    for (int x = 0; x < src.width; x++) {
      final img.Pixel px = src.getPixel(x, y);
      final int dr = px.r.toInt() - br;
      final int dg = px.g.toInt() - bg;
      final int db = px.b.toInt() - bb;
      final double dist =
          (dr * dr + dg * dg + db * db).toDouble().clamp(0.0, double.infinity);
      if (dist <= threshold * threshold) {
        // 背景：置纯白。
        out.setPixelRgba(x, y, 255, 255, 255, 255);
      }
      // 前景保留原色（out 由 src 拷贝而来，无需额外写入）。
    }
  }
  return out;
}

/// 估计浅色背景色：四边缘带状区域（内缩 [BackgroundSegmenter._kEdgeBandRatio]）
/// 像素的**中位 RGB**，并返回其亮度（(r+g+b)/3）。
(int, int, int, int) _estimateBackground(img.Image src) {
  final int bandH = (src.height * BackgroundSegmenter._kEdgeBandRatio)
      .round()
      .clamp(2, src.height ~/ 4);
  final int bandW = (src.width * BackgroundSegmenter._kEdgeBandRatio)
      .round()
      .clamp(2, src.width ~/ 4);

  final List<int> rs = <int>[];
  final List<int> gs = <int>[];
  final List<int> bs = <int>[];
  void addBand(int x0, int y0, int w, int h) {
    for (int y = y0; y < y0 + h; y++) {
      for (int x = x0; x < x0 + w; x++) {
        if (x < 0 || y < 0 || x >= src.width || y >= src.height) continue;
        final img.Pixel px = src.getPixel(x, y);
        rs.add(px.r.toInt());
        gs.add(px.g.toInt());
        bs.add(px.b.toInt());
      }
    }
  }

  // 上 / 下 / 左 / 右四条边带。
  addBand(0, 0, src.width, bandH);
  addBand(0, src.height - bandH, src.width, bandH);
  addBand(0, 0, bandW, src.height);
  addBand(src.width - bandW, 0, bandW, src.height);

  rs.sort();
  gs.sort();
  bs.sort();
  final int r = rs[rs.length ~/ 2];
  final int g = gs[gs.length ~/ 2];
  final int b = bs[bs.length ~/ 2];
  final int brightness = (r + g + b) ~/ 3;
  return (r, g, b, brightness);
}
