import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'constants.dart';

/// 提取到的主色结果。
class DominantColor {
  /// 匹配到的中文颜色名（来自 [kColorMap]，如 '红色'）。
  final String name;

  /// 对应十六进制色值（如 '#E53935'）。
  final String hex;

  /// 主色占采样像素的比例（0~1）。
  final double ratio;

  const DominantColor({required this.name, required this.hex, required this.ratio});

  @override
  String toString() => 'DominantColor($name, $hex, ${ratio.toStringAsFixed(2)})';
}

/// 主色提取封装（**简化颜色聚类**，替代未集成的 MobileNetV3 TFLite 分类）。
///
/// 实现（全部本地、isolate 执行、零网络）：
/// 1. 解码图片并缩放到最长边 ≤96px（加速 + 抗噪）；
/// 2. 估计**背景色**：取四角区域像素中位 RGB；
/// 3. 若背景为浅色（亮度 ≥128，约定浅色背景拍摄），**排除与背景色差
///    ≤60 的像素**（拍摄背景），剩余像素即前景（衣物）区域；
///    前景占比过小（<10%）时视为纯背景图，回退全图；
/// 4. 对（前景）像素按 **8×8×8 RGB 量化**统计直方图，取频次最高桶；
/// 5. 将代表色与 [kColorMap] 20 色做 RGB 欧氏距离最近匹配，得到中文名。
///
/// 未来接入 MobileNetV3 TFLite 多标签分类后，本类可作为 fallback 保留
/// （TFLite 负责属性识别，颜色仍可由此聚类给出）。
class ColorExtractor {
  ColorExtractor._();

  static final ColorExtractor instance = ColorExtractor._();

  /// 采样缩放到的最长边（px）。
  static const int _kSampleMaxSide = 96;

  /// 前景/背景判定色差阈值（RGB 欧氏距离，与 BackgroundSegmenter 一致）。
  static const double _kBackgroundDiff = 60;

  /// 深色背景判定亮度阈值（背景亮度 < 该值视为深色，不排除背景）。
  static const int _kMinBackgroundBrightness = 128;

  /// 前景占采样比例下限：低于该值视为纯背景图，回退全图直方图。
  static const double _kMinForegroundRatio = 0.10;

  /// 从图片文件提取主色（**后台 isolate 执行，不阻塞 UI**）。
  ///
  /// 解码失败 / 无像素返回 null。
  Future<DominantColor?> extractDominantColor(File image) async {
    final Uint8List bytes = await image.readAsBytes();
    return compute<Uint8List, DominantColor?>(
      dominantColorFromImageBytes,
      bytes,
    );
  }
}

/// isolate 内：从图片字节提取主色（顶层静态，可跨 isolate 发送）。
///
/// 见 [ColorExtractor] 的算法说明；[avoidLightBackground] 为 true 时排除
/// 浅色拍摄背景（默认开启，衣物照片常见浅色背景）。
DominantColor? dominantColorFromImageBytes(
  Uint8List bytes, {
  bool avoidLightBackground = true,
}) {
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    return null; // 解码异常（非法字节等）视为无法识别。
  }
  if (decoded == null) return null;

  // 1) 缩小到采样尺寸（保持纵横比），降低像素遍历成本。
  final img.Image small = decoded.width >= decoded.height
      ? img.copyResize(decoded, width: ColorExtractor._kSampleMaxSide)
      : img.copyResize(decoded, height: ColorExtractor._kSampleMaxSide);

  // 2) 步进采样像素（忽略透明）。
  final List<(int, int, int)> samples = <(int, int, int)>[];
  for (int y = 0; y < small.height; y += 3) {
    for (int x = 0; x < small.width; x += 3) {
      final img.Pixel px = small.getPixel(x, y);
      if (px.a < 128) continue;
      samples.add((px.r.toInt(), px.g.toInt(), px.b.toInt()));
    }
  }
  if (samples.isEmpty) return null;

  // 3) 浅色背景排除：估计四角背景色，剔除与背景相近的像素得到前景池。
  final (int br, int bg, int bb, int brightness) =
      _estimateCornerBackground(small);
  List<(int, int, int)> pool = samples;
  if (avoidLightBackground && brightness >= ColorExtractor._kMinBackgroundBrightness) {
    final List<(int, int, int)> fg = samples
        .where(((int r, int g, int b) s) =>
            _rgbDistance(s.$1 - br, s.$2 - bg, s.$3 - bb) >
            ColorExtractor._kBackgroundDiff)
        .toList();
    // 前景过少视为纯背景图，回退全图（避免纯白/纯色图误判为空）。
    if (fg.length >= samples.length * ColorExtractor._kMinForegroundRatio) {
      pool = fg;
    }
  }

  // 4) 8×8×8 量化直方图，取频次最高桶。
  final List<int> hist = List<int>.filled(8 * 8 * 8, 0);
  for (final (int r, int g, int b) in pool) {
    hist[((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)]++;
  }
  int bestBin = 0;
  int bestCount = 0;
  for (int i = 0; i < hist.length; i++) {
    if (hist[i] > bestCount) {
      bestCount = hist[i];
      bestBin = i;
    }
  }
  if (bestCount == 0) return null;

  // 5) 桶代表色 → 最近色板中文名。
  final (int r, int g, int b) = _binRgb(bestBin);
  final DominantColor? nearest = nearestColorNameForRgb(r, g, b);
  if (nearest == null) return null;
  return DominantColor(
    name: nearest.name,
    hex: nearest.hex,
    ratio: bestCount / pool.length,
  );
}

/// 估计背景色：取图像**四角 12×12 区域**像素的中位 RGB 与亮度。
///
/// 四角是拍摄背景最稳定的区域（衣物通常位于画面中央）。
(int, int, int, int) _estimateCornerBackground(img.Image src) {
  final int size = 12.clamp(2, (src.width < src.height ? src.width : src.height) ~/ 2);
  final List<int> rs = <int>[];
  final List<int> gs = <int>[];
  final List<int> bs = <int>[];
  void addCorner(int x0, int y0) {
    for (int y = y0; y < y0 + size && y < src.height; y++) {
      for (int x = x0; x < x0 + size && x < src.width; x++) {
        final img.Pixel px = src.getPixel(x, y);
        rs.add(px.r.toInt());
        gs.add(px.g.toInt());
        bs.add(px.b.toInt());
      }
    }
  }

  addCorner(0, 0);
  addCorner(src.width - size, 0);
  addCorner(0, src.height - size);
  addCorner(src.width - size, src.height - size);

  rs.sort();
  gs.sort();
  bs.sort();
  final int r = rs[rs.length ~/ 2];
  final int g = gs[gs.length ~/ 2];
  final int b = bs[bs.length ~/ 2];
  return (r, g, b, (r + g + b) ~/ 3);
}

/// RGB 分量差的欧氏距离。
double _rgbDistance(int dr, int dg, int db) {
  return (dr * dr + dg * dg + db * db).toDouble().clamp(0.0, double.infinity);
}

/// 8×8×8 桶索引 → 桶中心 RGB（每通道 +16 取中心）。
(int, int, int) _binRgb(int bin) {
  final int r = (bin >> 6) & 7;
  final int g = (bin >> 3) & 7;
  final int b = bin & 7;
  return (r * 32 + 16, g * 32 + 16, b * 32 + 16);
}

/// 将 RGB 颜色匹配到 [kColorMap] 中距离最近的颜色名；无任何命中返回 null。
///
/// 距离为 RGB 欧氏距离；kColorMap 20 色覆盖常见服装色，总能给出最近色。
/// 近白 / 近黑优先归入「白色 / 黑色」（色板中米色 #F5F5DC 比白色更接近
/// 高亮灰，直接走距离会误判，故先做黑白特殊化）。
DominantColor? nearestColorNameForRgb(int r, int g, int b) {
  if (r >= 235 && g >= 235 && b >= 235) {
    return const DominantColor(name: '白色', hex: '#FFFFFF', ratio: 0);
  }
  if (r <= 25 && g <= 25 && b <= 25) {
    return const DominantColor(name: '黑色', hex: '#000000', ratio: 0);
  }
  DominantColor? best;
  int bestDist = 1 << 30;
  kColorMap.forEach((String name, String hex) {
    final (int hr, int hg, int hb) = _parseHex(hex);
    final int dr = r - hr;
    final int dg = g - hg;
    final int db = b - hb;
    final int dist = dr * dr + dg * dg + db * db;
    if (dist < bestDist) {
      bestDist = dist;
      best = DominantColor(name: name, hex: hex, ratio: 0);
    }
  });
  return best;
}

/// '#RRGGBB' → (R, G, B)；非法返回 (0,0,0)。
(int, int, int) _parseHex(String hex) {
  final String cleaned = hex.replaceFirst('#', '');
  final int? value = int.tryParse(cleaned, radix: 16);
  if (value == null) return (0, 0, 0);
  return ((value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF);
}
