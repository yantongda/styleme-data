import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// 背景填充方式。
enum BackgroundFill {
  /// 替换为浅灰（默认，衣橱统一展示用）。
  lightGray,

  /// 透明（保留 alpha 通道，便于后续合成）。
  transparent,
}

/// 衣物分割结果。
class SegmentationResult {
  /// 输出图片路径（PNG；浅灰或透明背景）。
  final String outputPath;

  /// 是否使用真实神经网络后端（否则为启发式兜底）。
  final bool usedNativeModel;

  const SegmentationResult({
    required this.outputPath,
    this.usedNativeModel = false,
  });
}

/// 衣物分割 / 自动抠图服务。
///
/// **统一接口设计**：
/// - 真实后端接入后（引入 tflite_flutter 并放置 DeepLabV3 .tflite），
///   将 [useNativeBackend] 置 true 并在 [_nativeRemoveBackground] 内推理前景掩码，
///   业务代码零改动；
/// - 当前离线环境未引入 tflite_flutter，默认走 [removeBackgroundHeuristic]
///   启发式兜底：从四角基于背景色 flood-fill 标记背景区域 → 替换为浅灰 / 透明，
///   支持 [edgeSoftness] 手动微调边缘（侵蚀前景以裁掉毛边）；
/// - 所有计算在后台 isolate 执行，不阻塞 UI。
class ImageSegmentationService {
  ImageSegmentationService._();

  static final ImageSegmentationService instance =
      ImageSegmentationService._();

  /// 是否启用真实神经网络后端（默认 false，走启发式兜底）。
  bool useNativeBackend = false;

  /// 输出目录覆盖（测试注入），null 时与输入同目录。
  static Directory Function(String inputPath)? outDirOverride;

  /// 自动抠图：移除背景，替换为 [fill]（浅灰 / 透明）。
  ///
  /// [edgeSoftness]：边缘柔化/裁切像素数（手动微调边缘，0=不裁）。
  /// [threshold]：背景判定阈值（RGB 欧氏距离，越小越严格只去除纯背景）。
  Future<SegmentationResult> removeBackground(
    File image, {
    BackgroundFill fill = BackgroundFill.lightGray,
    int edgeSoftness = 4,
    double threshold = 38.0,
  }) async {
    if (useNativeBackend) {
      try {
        return await _nativeRemoveBackground(
          image.path,
          fill,
          edgeSoftness,
          threshold,
        );
      } on UnsupportedError {
        // 未真正接入原生后端：回退启发式。
      } catch (_) {
        // 原生推理异常：回退启发式。
      }
    }
    final String outPath = await compute<_SegMsg, String>(
      _removeBackgroundHeuristicInIsolate,
      (
        inputPath: image.path,
        fillIndex: fill.index,
        edgeSoftness: edgeSoftness,
        threshold: threshold,
      ),
    );
    return SegmentationResult(outputPath: outPath, usedNativeModel: false);
  }

  /// 真实分割（预留接缝）：DeepLabV3 TFLite 推理前景掩码。
  Future<SegmentationResult> _nativeRemoveBackground(
    String path,
    BackgroundFill fill,
    int edgeSoftness,
    double threshold,
  ) {
    throw UnsupportedError(
      '真实衣物分割后端未接入：请引入 tflite_flutter 并放置 segmentation.tflite，'
      '随后在 ImageSegmentationService 内实现 DeepLabV3 推理。',
    );
  }
}

/// 分割消息（记录类型，跨 isolate 可序列化）。
typedef _SegMsg = ({
  String inputPath,
  int fillIndex,
  int edgeSoftness,
  double threshold,
});

// ==================== 启发式（isolate 内） ====================

/// isolate 内：四角 flood-fill 背景移除。
///
/// 策略：取图像四边像素估计背景主色；从四角出发，仅对「与背景色距离低于阈值
/// 且与边界连通」的像素标记为背景（避免误删衣物内部同色区域）；[edgeSoftness]
/// 将背景掩码向内侵蚀若干像素以裁掉衣物毛边；最后按 [fill] 合成输出。
String _removeBackgroundHeuristicInIsolate(_SegMsg msg) {
  final File f = File(msg.inputPath);
  if (!f.existsSync()) return msg.inputPath; // 解码失败兜底原图
  final img.Image? decoded = img.decodeImage(f.readAsBytesSync());
  if (decoded == null) return msg.inputPath;

  // 限制尺寸，控制耗时与内存（保留足够细节）。
  final img.Image src = decoded.width > 768 || decoded.height > 768
      ? img.copyResize(decoded, width: 768)
      : decoded;
  final int w = src.width;
  final int h = src.height;

  // 背景主色：四边像素均值（裁剪极端值后取均值更稳健）。
  final List<(int, int, int)> border = <(int, int, int)>[];
  for (int x = 0; x < w; x += 2) {
    border.add(_px(src, x, 0));
    border.add(_px(src, x, h - 1));
  }
  for (int y = 0; y < h; y += 2) {
    border.add(_px(src, 0, y));
    border.add(_px(src, w - 1, y));
  }
  int br = 0, bg = 0, bb = 0;
  for (final (int r, int g, int b) in border) {
    br += r;
    bg += g;
    bb += b;
  }
  final int n = border.length;
  final int bgR = (br / n).round();
  final int bgG = (bg / n).round();
  final int bgB = (bb / n).round();

  // 背景掩码：1=背景，0=前景。
  final Uint8List mask = Uint8List(w * h); // 0
  final List<int> queue = <int>[];
  void tryEnqueue(int x, int y) {
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    final int idx = y * w + x;
    if (mask[idx] == 1) return;
    final (int r, int g, int b) = _px(src, x, y);
    final double d = math.sqrt(
      (r - bgR) * (r - bgR) + (g - bgG) * (g - bgG) + (b - bgB) * (b - bgB),
    );
    if (d <= msg.threshold) {
      mask[idx] = 1;
      queue.add(idx);
    }
  }

  // 从四角开始 flood-fill（仅连通到边界的背景被剔除）。
  tryEnqueue(0, 0);
  tryEnqueue(w - 1, 0);
  tryEnqueue(0, h - 1);
  tryEnqueue(w - 1, h - 1);
  while (queue.isNotEmpty) {
    final int idx = queue.removeLast();
    final int x = idx % w;
    final int y = idx ~/ w;
    tryEnqueue(x + 1, y);
    tryEnqueue(x - 1, y);
    tryEnqueue(x, y + 1);
    tryEnqueue(x, y - 1);
  }

  // 边缘柔化：将背景掩码向内侵蚀 [edgeSoftness] 像素（裁掉衣物毛边）。
  if (msg.edgeSoftness > 0) {
    _erodeFg(mask, w, h, msg.edgeSoftness);
  }

  // 合成输出：背景 → 浅灰 / 透明；前景保留原色。
  final img.Image out = img.Image(width: w, height: h, numChannels: 4);
  final BackgroundFill fill = BackgroundFill.values[msg.fillIndex];
  const int gray = 0xEA; // 浅灰 0xEA
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final int idx = y * w + x;
      final img.Pixel s = src.getPixel(x, y);
      if (mask[idx] == 1) {
        if (fill == BackgroundFill.lightGray) {
          out.setPixelRgba(x, y, gray, gray, gray, 255);
        } else {
          out.setPixelRgba(x, y, s.r, s.g, s.b, 0); // 透明
        }
      } else {
        out.setPixelRgba(x, y, s.r, s.g, s.b, 255);
      }
    }
  }

  // 落盘：与输入同目录（或覆盖目录），文件名加 _nobg 后缀。
  final Directory outDir = ImageSegmentationService.outDirOverride != null
      ? ImageSegmentationService.outDirOverride!(msg.inputPath)
      : Directory(p.dirname(msg.inputPath));
  final String base = p.basenameWithoutExtension(msg.inputPath);
  final String outName = '${base}_nobg.png';
  final File outFile = File(p.join(outDir.path, outName));
  outFile.writeAsBytesSync(img.encodePng(out));
  return outFile.path;
}

/// 侵蚀前景（将背景掩码向外扩张 [k] 像素，即前景向内缩）。
void _erodeFg(Uint8List mask, int w, int h, int k) {
  for (int iter = 0; iter < k; iter++) {
    final Uint8List next = Uint8List.fromList(mask);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final int idx = y * w + x;
        if (mask[idx] == 1) continue; // 已是背景
        // 前景像素若四邻有背景，则被侵蚀为背景。
        bool touchesBg = false;
        if (x > 0 && mask[idx - 1] == 1) touchesBg = true;
        if (x < w - 1 && mask[idx + 1] == 1) touchesBg = true;
        if (y > 0 && mask[idx - w] == 1) touchesBg = true;
        if (y < h - 1 && mask[idx + w] == 1) touchesBg = true;
        if (touchesBg) next[idx] = 1;
      }
    }
    mask.setAll(0, next);
  }
}

/// 取像素 (r,g,b)。
(int, int, int) _px(img.Image src, int x, int y) {
  final img.Pixel p = src.getPixel(x, y);
  return (p.r.toInt(), p.g.toInt(), p.b.toInt());
}
