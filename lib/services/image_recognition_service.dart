import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../core/constants.dart';

/// 图像识别结果（衣物品类 / 主色 / 图案）。
///
/// [category]/[subcategory] 由真实分类模型（MobileNetV3 等）填充；在未接入
/// 神经后端时（本环境离线、未引入 tflite_flutter）由启发式兜底，[category]
/// 留空，仅保证 [colorName]/[colorHex]/[pattern] 可用，供录入自动填充。
class RecognitionResult {
  /// 品类码（启发式下为 null，需用户选择）。
  final String? category;

  /// 子品类码（同上）。
  final String? subcategory;

  /// 主色中文名（取近邻 [kColorMap]）。
  final String colorName;

  /// 主色十六进制（含 #）。
  final String colorHex;

  /// 图案码（solid / stripe / check / print / unknown）。
  final String patternCode;

  /// 图案中文标签。
  final String patternLabel;

  /// 置信度 0~1（启发式给出中等置信，真实模型更高）。
  final double confidence;

  /// 是否使用真实神经网络后端（否则为启发式兜底）。
  final bool usedNativeModel;

  const RecognitionResult({
    this.category,
    this.subcategory,
    required this.colorName,
    required this.colorHex,
    required this.patternCode,
    required this.patternLabel,
    required this.confidence,
    this.usedNativeModel = false,
  });

  /// 录入页自动填充映射（仅含可自动推断的字段，品类留待用户选择）。
  Map<String, dynamic> toPrefill() => <String, dynamic>{
        'colorName': colorName,
        'colorHex': colorHex,
        'pattern': patternCode,
      };

  @override
  String toString() =>
      'RecognitionResult(color=$colorName, hex=$colorHex, pattern=$patternLabel, '
      'conf=$confidence, native=$usedNativeModel)';
}

/// 图像识别服务（衣物分类 / 主色 / 图案）。
///
/// **统一接口设计**：
/// - 真实后端接入后（引入 tflite_flutter 并放置 MobileNetV3 .tflite），
///   将 [useNativeBackend] 置 true 并在 [_nativeAnalyze] 内推理，业务代码零改动；
/// - 当前离线环境未引入 tflite_flutter，默认走 [analyzeHeuristic] 启发式兜底
///   （主色近邻匹配 + 图案方差判定），保证「录入自动填充」真实可用；
/// - 所有计算在后台 isolate 执行，不阻塞 UI。
class ImageRecognitionService {
  ImageRecognitionService._();

  static final ImageRecognitionService instance = ImageRecognitionService._();

  /// 是否启用真实神经网络后端（默认 false，走启发式兜底）。
  ///
  /// 接入方式：引入 `tflite_flutter`、预置 `vision.tflite`，置 true 即可。
  bool useNativeBackend = false;

  /// 分析衣物图片：返回品类 / 主色 / 图案。
  ///
  /// [image] 为本地沙盒图片路径；失败返回保守结果（黑色 / 纯色，confidence 0）。
  Future<RecognitionResult> analyze(File image) async {
    if (useNativeBackend) {
      try {
        return await _nativeAnalyze(image.path);
      } on UnsupportedError {
        // 未真正接入原生后端（如库缺失）：回退启发式，保证功能可用。
      } catch (_) {
        // 原生推理异常：回退启发式。
      }
    }
    return compute<String, RecognitionResult>(_analyzeHeuristicInIsolate, image.path);
  }

  /// 真实神经网络识别（预留接缝）：MobileNetV3 TFLite 推理分类 + 主色。
  ///
  /// 当前为占位：未引入 tflite_flutter 时调用会抛出 [UnsupportedError]，
  /// 由 [analyze] 捕获并回退启发式。接入后替换为实际解释器推理逻辑。
  Future<RecognitionResult> _nativeAnalyze(String path) {
    throw UnsupportedError(
      '真实图像识别后端未接入：请引入 tflite_flutter 并放置 vision.tflite，'
      '随后在 ImageRecognitionService 内实现 MobileNetV3 推理。',
    );
  }
}

// ==================== 启发式（isolate 内） ====================

/// 解析 #RRGGBB 为 (r,g,b)。
(int, int, int) _hexToRgb(String hex) {
  final String h = hex.replaceAll('#', '');
  final int v = int.parse(h, radix: 16);
  return ((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF);
}

/// 计算颜色与 [kColorMap] 中各色的欧氏距离，返回最近的中文名 + 十六进制。
(String, String) _nearestColorName(int r, int g, int b) {
  String bestName = '黑色';
  String bestHex = '#000000';
  double best = double.infinity;
  for (final MapEntry<String, String> e in kColorMap.entries) {
    final (int cr, int cg, int cb) = _hexToRgb(e.value);
    final double d = ((r - cr) * (r - cr) +
            (g - cg) * (g - cg) +
            (b - cb) * (b - cb))
        .toDouble();
    if (d < best) {
      best = d;
      bestName = e.key;
      bestHex = e.value;
    }
  }
  return (bestName, bestHex);
}

/// 判断像素是否接近纯白 / 纯黑（背景可能性高）。
bool _isNearMono(int r, int g, int b) {
  final int max = [r, g, b].reduce((int a, int b) => a > b ? a : b);
  final int min = [r, g, b].reduce((int a, int b) => a < b ? a : b);
  return max >= 240 || min <= 18;
}

/// isolate 内：启发式分析衣物主色与图案。
///
/// 主色：量化直方图取出现最多的颜色桶；若该桶占比过高且接近纯白/纯黑
/// （疑似背景），则取次多的非背景色桶作为主色，避免把背景当成衣服色。
/// 图案：基于亮度局部标准差与横/纵梯度判定 纯色 / 条纹 / 格纹 / 印花。
RecognitionResult _analyzeHeuristicInIsolate(String path) {
  final File f = File(path);
  if (!f.existsSync()) {
    return const RecognitionResult(
      colorName: '黑色',
      colorHex: '#000000',
      patternCode: 'solid',
      patternLabel: '纯色',
      confidence: 0.0,
    );
  }
  final img.Image? decoded = img.decodeImage(f.readAsBytesSync());
  if (decoded == null) {
    return const RecognitionResult(
      colorName: '黑色',
      colorHex: '#000000',
      patternCode: 'solid',
      patternLabel: '纯色',
      confidence: 0.0,
    );
  }
  final img.Image small = img.copyResize(decoded, width: 256);
  final int w = small.width;
  final int h = small.height;

  // 量化直方图：(r>>4,g>>4,b>>4) 为键；记录计数与累计 rgb 求和。
  final Map<int, int> hist = <int, int>{};
  final Map<int, (int, int, int)> sum = <int, (int, int, int)>{};
  int total = 0;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final img.Pixel px = small.getPixel(x, y);
      final int r = px.r.toInt();
      final int g = px.g.toInt();
      final int b = px.b.toInt();
      final int key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
      hist[key] = (hist[key] ?? 0) + 1;
      final (int sr, int sg, int sb) = sum[key] ?? (0, 0, 0);
      sum[key] = (sr + r, sg + g, sb + b);
      total++;
    }
  }

  // 取出现最多的前若干桶，跳过疑似背景（占比高且近白/黑）。
  final List<MapEntry<int, int>> sorted = hist.entries.toList()
    ..sort((MapEntry<int, int> a, MapEntry<int, int> b) => b.value.compareTo(a.value));

  int chosenKey = sorted.first.key;
  for (final MapEntry<int, int> e in sorted.take(5)) {
    final (int r, int g, int b) = sum[e.key]!;
    final int n = e.value;
    final double ratio = n / total;
    if (ratio > 0.45 && _isNearMono(
        (r / n).round(), (g / n).round(), (b / n).round())) {
      continue; // 疑似背景，跳过
    }
    chosenKey = e.key;
    break;
  }

  final (int sr, int sg, int sb) = sum[chosenKey]!;
  final int cn = hist[chosenKey]!;
  final int ar = (sr / cn).round();
  final int ag = (sg / cn).round();
  final int ab = (sb / cn).round();
  final (String colorName, String colorHex) = _nearestColorName(ar, ag, ab);

  // 图案：采样亮度局部标准差 + 横纵梯度均值。
  final (String patternCode, String patternLabel, double conf) =
      _detectPattern(small);

  return RecognitionResult(
    colorName: colorName,
    colorHex: colorHex,
    patternCode: patternCode,
    patternLabel: patternLabel,
    confidence: conf,
    usedNativeModel: false,
  );
}

/// 图案启发式：基于亮度统计与梯度方向判定。
(String, String, double) _detectPattern(img.Image small) {
  final int w = small.width;
  final int h = small.height;
  // 1) 整体亮度标准差：极低 → 纯色。
  double sumL = 0;
  final List<double> lum = <double>[];
  for (int y = 0; y < h; y += 2) {
    for (int x = 0; x < w; x += 2) {
      final img.Pixel px = small.getPixel(x, y);
      final double l = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
      lum.add(l);
      sumL += l;
    }
  }
  final int n = lum.length;
  if (n == 0) {
    return ('solid', '纯色', 0.6);
  }
  final double mean = sumL / n;
  double varSum = 0;
  for (final double l in lum) {
    varSum += (l - mean) * (l - mean);
  }
  final double std = math.sqrt(varSum / n);

  if (std < 12) {
    return ('solid', '纯色', 0.7); // 亮度几乎无变化，判定纯色
  }

  // 2) 横纵梯度均值：横向梯度大、纵向小 → 竖条纹；反之横条纹；两者都大 → 格纹；
  //    否则印花。
  double gx = 0;
  double gy = 0;
  int gCount = 0;
  for (int y = 1; y < h - 1; y += 3) {
    for (int x = 1; x < w - 1; x += 3) {
      final img.Pixel p = small.getPixel(x, y);
      final img.Pixel pxR = small.getPixel(x + 1, y);
      final img.Pixel pxD = small.getPixel(x, y + 1);
      final double l0 = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
      final double lR = 0.299 * pxR.r + 0.587 * pxR.g + 0.114 * pxR.b;
      final double lD = 0.299 * pxD.r + 0.587 * pxD.g + 0.114 * pxD.b;
      gx += (lR - l0).abs();
      gy += (lD - l0).abs();
      gCount++;
    }
  }
  if (gCount == 0) return ('print', '印花', 0.5);
  gx /= gCount;
  gy /= gCount;

  // 条纹/格纹阈值：梯度方向性明显（一方向显著高于另一）。
  final double ratio = (gx + 1e-6) / (gy + 1e-6);
  if (ratio > 1.6 || ratio < 0.62) {
    // 方向性强 → 条纹；两个方向都强 → 格纹（这里 gx/gy 都较大时）。
    if (gx > 18 && gy > 18) return ('check', '格纹', 0.55);
    return ('stripe', '条纹', 0.6);
  }
  return ('print', '印花', 0.55);
}
