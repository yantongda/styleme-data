import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// 自动分区检测：从家具照片中检测水平/垂直分隔线，生成默认分区。
///
/// 算法（全部本地、纯 Dart、可单测）：
/// 1. 解码并缩放到最长边 ≤200px（加速 + 抗噪）；
/// 2. 转灰度（加权亮度）；
/// 3. Sobel 简化边缘检测（|dx|+|dy|）；
/// 4. 行/列投影边缘强度 → 平滑 → 局部极大值 + 相对阈值 → 分隔线候选；
/// 5. 间距过近的候选合并（保留更强的一条）；
/// 6. 归一化（0..1）输出；由 [buildZonesFromLines] 组合成分区矩形。
///
/// 检测效果不佳时，标注页提供手动模式（拖拽 / 增删线）兜底。
class ZoneDetectionService {
  ZoneDetectionService._();

  /// 检测缩放的最长边（px）。
  static const int kMaxSide = 200;

  /// 边缘强度相对阈值（相对行/列投影最大值）。
  static const double kThresholdRatio = 0.15;

  /// 分隔线最小间距（相对高/宽比例）：同一实体的上下两条边缘会被合并。
  static const double kMinGapRatio = 0.06;

  /// 从图片字节检测分隔线（**后台 isolate 执行**）。
  ///
  /// 解码失败返回空结果（上层回退手动模式）。
  static Future<ZoneDetectionResult> detect(Uint8List bytes) {
    return compute<Uint8List, ZoneDetectionResult>(
      _detectInIsolate,
      bytes,
    );
  }

  /// isolate 入口：包装纯函数，返回可跨 isolate 发送的结果。
  static ZoneDetectionResult _detectInIsolate(Uint8List bytes) {
    return detectLinesFromBytes(bytes);
  }

  /// 纯函数：检测水平与垂直分隔线（归一化 0..1，已排序、去重）。
  static ZoneDetectionResult detectLinesFromBytes(
    Uint8List bytes, {
    int maxSide = kMaxSide,
    double thresholdRatio = kThresholdRatio,
    double minGapRatio = kMinGapRatio,
  }) {
    final img.Image? decoded;
    try {
      decoded = img.decodeImage(bytes);
    } catch (_) {
      // 非法字节：image 包部分解码器会抛异常而非返回 null。
      return const ZoneDetectionResult();
    }
    if (decoded == null) {
      return const ZoneDetectionResult();
    }
    // 仅当最长边超过 maxSide 时缩小（**绝不放大**：最近邻上采样会在
    // 边界处产生周期性条纹伪影，被误判为竖直分隔线）。线性插值抗噪。
    final int longestSide =
        decoded.width >= decoded.height ? decoded.width : decoded.height;
    img.Image small = decoded;
    if (longestSide > maxSide) {
      small = decoded.width >= decoded.height
          ? img.copyResize(
              decoded,
              width: maxSide,
              interpolation: img.Interpolation.linear,
            )
          : img.copyResize(
              decoded,
              height: maxSide,
              interpolation: img.Interpolation.linear,
            );
    }

    final List<double> rowDensity = _rowEdgeDensity(small);
    final List<double> colDensity = _columnEdgeDensity(small);

    final List<double> h = _findSeparators(
      rowDensity,
      minGap: (small.height * minGapRatio).clamp(2, small.height).toDouble(),
      thresholdRatio: thresholdRatio,
    ).map((double v) => (v / small.height).clamp(0.0, 1.0)).toList();
    final List<double> v = _findSeparators(
      colDensity,
      minGap: (small.width * minGapRatio).clamp(2, small.width).toDouble(),
      thresholdRatio: thresholdRatio,
    ).map((double v) => (v / small.width).clamp(0.0, 1.0)).toList();

    return ZoneDetectionResult(
      horizontalLines: h,
      verticalLines: v,
    );
  }

  /// 行边缘密度投影（每行平均 Sobel 幅值）。
  static List<double> _rowEdgeDensity(img.Image src) {
    final List<double> rows = List<double>.filled(src.height, 0);
    for (int y = 0; y < src.height; y++) {
      double sum = 0;
      for (int x = 0; x < src.width; x++) {
        sum += _magnitudeAt(src, x, y);
      }
      rows[y] = sum / src.width;
    }
    return _smooth(rows);
  }

  /// 列边缘密度投影（每列平均 Sobel 幅值）。
  static List<double> _columnEdgeDensity(img.Image src) {
    final List<double> cols = List<double>.filled(src.width, 0);
    for (int x = 0; x < src.width; x++) {
      double sum = 0;
      for (int y = 0; y < src.height; y++) {
        sum += _magnitudeAt(src, x, y);
      }
      cols[x] = sum / src.height;
    }
    return _smooth(cols);
  }

  /// 像素 Sobel 幅值（|dx| + |dy|，简化版；边缘处大、平坦区≈0）。
  static double _magnitudeAt(img.Image src, int x, int y) {
    int lum(int px, int py) {
      final img.Pixel p = src.getPixel(px, py);
      return (p.r * 0.299 + p.g * 0.587 + p.b * 0.114).round();
    }

    final int l = lum(x, y);
    final int lx1 = x + 1 < src.width ? lum(x + 1, y) : l;
    final int lx0 = x - 1 >= 0 ? lum(x - 1, y) : l;
    final int ly1 = y + 1 < src.height ? lum(x, y + 1) : l;
    final int ly0 = y - 1 >= 0 ? lum(x, y - 1) : l;
    final int dx = (lx1 - lx0).abs();
    final int dy = (ly1 - ly0).abs();
    return (dx + dy).toDouble();
  }

  /// 3 点移动平均平滑（保留峰值位置）。
  static List<double> _smooth(List<double> data) {
    final List<double> out = List<double>.filled(data.length, 0);
    for (int i = 0; i < data.length; i++) {
      final double a = i > 0 ? data[i - 1] : data[i];
      final double b = data[i];
      final double c = i + 1 < data.length ? data[i + 1] : data[i];
      out[i] = (a + b + c) / 3;
    }
    return out;
  }

  /// 从一维密度投影中找分隔线位置（像素索引）。
  ///
  /// - 平坦判别：峰值须显著高于中位数（max/median ≥ 2），否则投影均匀、
  ///   无分隔线（避免把「通宽水平条」的平坦竖直投影误判为多条竖线）；
  /// - 相对阈值：密度 ≥ 最大值 × [thresholdRatio]；
  /// - 平台中心：连续相等的高密度平台取中心（条的上下双边缘靠 [minGap] 合并）；
  /// - 间距约束：间隔 < [minGap] 的候选合并，保留强度更大者。
  static List<double> _findSeparators(
    List<double> density, {
    required double minGap,
    required double thresholdRatio,
  }) {
    if (density.length < 3) return const <double>[];
    double maxD = 0;
    for (final double d in density) {
      if (d > maxD) maxD = d;
    }
    if (maxD <= 0) return const <double>[];

    // 平坦判别：峰值不显著 → 无分隔线。
    final List<double> sorted = <double>[...density]..sort();
    final double median = sorted[sorted.length ~/ 2];
    if (median > 0 && maxD / median < 2.0) return const <double>[];

    final double threshold = maxD * thresholdRatio;

    // 1) 平台中心：连续相等且两侧严格更低的密度平台（须超阈值）。
    final List<int> candidates = <int>[];
    int i = 1;
    while (i < density.length - 1) {
      final double v = density[i];
      if (v < threshold) {
        i++;
        continue;
      }
      int start = i;
      while (start > 0 && (density[start - 1] - v).abs() < 1e-9) {
        start--;
      }
      int end = i;
      while (end < density.length - 1 &&
          (density[end + 1] - v).abs() < 1e-9) {
        end++;
      }
      final bool leftLower = start == 0 || density[start - 1] < v;
      final bool rightLower =
          end == density.length - 1 || density[end + 1] < v;
      if (leftLower && rightLower) {
        candidates.add((start + end) ~/ 2);
      }
      i = end + 1;
    }
    if (candidates.isEmpty) return const <double>[];

    // 2) 按密度降序排序，贪心合并过近候选（保留强度更大者）。
    candidates.sort((int a, int b) => density[b].compareTo(density[a]));
    final List<double> accepted = <double>[];
    for (final int c in candidates) {
      bool tooClose = false;
      for (final double a in accepted) {
        if ((a - c).abs() < minGap) {
          tooClose = true;
          break;
        }
      }
      if (!tooClose) accepted.add(c.toDouble());
    }
    accepted.sort();
    return accepted;
  }

  /// 由分隔线生成默认分区（自上而下、自左而右编号）。
  ///
  /// [lines] 为检测或手动调整后的分隔线（归一化 0..1，边界 0/1 自动补齐）。
  /// 分区名默认 A区 / B区 / C区…，类型默认层板（shelf），
  /// 标注页可重命名 / 改类型。
  static List<DetectedZone> buildZonesFromLines(
    List<double> horizontalLines,
    List<double> verticalLines,
  ) {
    final List<double> yb = <double>[0, ..._sortedUnique(horizontalLines), 1];
    final List<double> xb = <double>[0, ..._sortedUnique(verticalLines), 1];
    final List<DetectedZone> zones = <DetectedZone>[];
    int index = 0;
    for (int i = 0; i < yb.length - 1; i++) {
      for (int j = 0; j < xb.length - 1; j++) {
        final double y1 = yb[i].clamp(0.0, 1.0);
        final double y2 = yb[i + 1].clamp(0.0, 1.0);
        final double x1 = xb[j].clamp(0.0, 1.0);
        final double x2 = xb[j + 1].clamp(0.0, 1.0);
        if (y2 - y1 <= 0.001 || x2 - x1 <= 0.001) continue;
        zones.add(
          DetectedZone(
            key: 'b${i}_c$j',
            name: _defaultZoneName(index),
            zoneType: 'shelf',
            x1: x1,
            y1: y1,
            x2: x2,
            y2: y2,
          ),
        );
        index++;
      }
    }
    return zones;
  }

  static List<double> _sortedUnique(List<double> input) {
    final List<double> out = <double>[...input]
      ..removeWhere((double v) => v <= 0.001 || v >= 0.999);
    out.sort();
    final List<double> unique = <double>[];
    for (final double v in out) {
      if (unique.isEmpty || (v - unique.last).abs() > 0.001) unique.add(v);
    }
    return unique;
  }

  /// 默认分区名：A区、B区、…、Z区（超 26 个继续 AA区）。
  static String _defaultZoneName(int index) {
    if (index < 26) {
      return '${String.fromCharCode(0x41 + index)}区';
    }
    return '${String.fromCharCode(0x41 + (index ~/ 26) - 1)}'
        '${String.fromCharCode(0x41 + index % 26)}区';
  }

  /// 是否为有效分区（面积足够大，过滤噪声矩形）。
  static bool isValidZone(DetectedZone z, {double minArea = 0.005}) {
    return (z.x2 - z.x1) * (z.y2 - z.y1) >= minArea;
  }
}

/// 检测结果（分隔线归一化坐标，已排序）。
class ZoneDetectionResult {
  final List<double> horizontalLines;
  final List<double> verticalLines;

  const ZoneDetectionResult({
    this.horizontalLines = const <double>[],
    this.verticalLines = const <double>[],
  });
}

/// 一个检测/标注分区（归一化坐标 0..1）。
class DetectedZone {
  /// 唯一键（标注页内部用，如 b0_c1）。
  final String key;

  /// 分区名（默认 A区…）。
  final String name;

  /// 类型码：rail / shelf / drawer / other。
  final String zoneType;

  final double x1;
  final double y1;
  final double x2;
  final double y2;

  const DetectedZone({
    required this.key,
    required this.name,
    required this.zoneType,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });

  DetectedZone copyWith({
    String? name,
    String? zoneType,
    double? x1,
    double? y1,
    double? x2,
    double? y2,
  }) {
    return DetectedZone(
      key: key,
      name: name ?? this.name,
      zoneType: zoneType ?? this.zoneType,
      x1: x1 ?? this.x1,
      y1: y1 ?? this.y1,
      x2: x2 ?? this.x2,
      y2: y2 ?? this.y2,
    );
  }
}
