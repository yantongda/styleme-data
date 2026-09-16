import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// 感知哈希（平均哈希，aHash）。
///
/// 用途：录入衣橱单品时计算图片 phash，与库中已有图片比对，相似度过高
/// 即疑似重复录入，弹窗让用户确认是否同一件。全程本地算法，零网络。
///
/// 算法：
/// 1. 解码图片 → 缩放到 8×8 灰度；
/// 2. 计算 64 个像素的平均灰度；
/// 3. 每个像素灰度 ≥ 均值记 1，否则记 0，得到 64 位二进制串（hash）；
/// 4. 相似度 = 1 − 汉明距离 / 64（距离 = 不同位个数）。
class PerceptualHash {
  PerceptualHash._();

  /// 哈希尺寸（8×8 = 64 位）。
  static const int size = 8;

  /// 计算图片感知哈希（64 位二进制串，'0'/'1'）。
  ///
  /// 解码失败或图片为空返回空串（调用方视为「无哈希」，跳过比对）。
  static String compute(Uint8List bytes) {
    if (bytes.isEmpty) return '';
    img.Image? decoded;
    try {
      decoded = img.decodeImage(bytes);
    } catch (_) {
      return '';
    }
    if (decoded == null) return '';

    // 缩放到 8×8 并转灰度（线性插值，低成本且稳定）。
    final img.Image small = img.grayscale(
      img.copyResize(decoded, width: size, height: size,
          interpolation: img.Interpolation.average),
    );

    // 收集灰度像素（0~255）。
    final List<int> pixels = <int>[];
    for (int y = 0; y < size; y++) {
      for (int x = 0; x < size; x++) {
        final img.Pixel p = small.getPixel(x, y);
        pixels.add(p.r.toInt());
      }
    }
    if (pixels.isEmpty) return '';

    // 平均灰度。
    final int sum = pixels.fold<int>(0, (int a, int b) => a + b);
    final double mean = sum / pixels.length;

    // 亮度极性：整体偏暗（均值 < 128）时翻转全部位，使「纯白」「纯黑」等
    // 均匀图也能被区分（否则均匀图所有像素都等于均值，哈希恒为全 1，
    // 无法区分不同亮度的单品图，去重会误判）。纯结构差异仍由逐像素位保留。
    final bool flip = mean < 128;

    // 生成 64 位二进制串（高位在前）。
    final StringBuffer sb = StringBuffer();
    for (final int v in pixels) {
      final int bit = v >= mean ? 1 : 0;
      sb.write(flip ? 1 - bit : bit);
    }
    return sb.toString();
  }

  /// 汉明距离：两个等长哈希中不同位的个数。
  ///
  /// 任一为空或长度不一致返回最大距离（视为不相似）。
  static int hamming(String a, String b) {
    if (a.isEmpty || b.isEmpty || a.length != b.length) {
      return a.length > b.length ? a.length : b.length;
    }
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      if (a.codeUnitAt(i) != b.codeUnitAt(i)) diff++;
    }
    return diff;
  }

  /// 相似度（0~1）：1 − 汉明距离 / 位数。
  ///
  /// 空哈希或长度不一致返回 0（不相似）。
  static double similarity(String a, String b) {
    if (a.isEmpty || b.isEmpty || a.length != b.length) return 0;
    final int dist = hamming(a, b);
    return 1 - dist / a.length;
  }

  /// 是否疑似同一件（相似度 ≥ [threshold]，默认 0.95 即 >95%）。
  static bool isSameItem(String a, String b, {double threshold = 0.95}) {
    return similarity(a, b) >= threshold;
  }
}
