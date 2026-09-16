import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'garment_keypoints.dart';

/// 采样到的像素（直通 alpha，便于保留抠图透明区）。
typedef RgbaPixel = ({int r, int g, int b, int a});

/// 双线性采样；坐标超出图像范围（含 1px 边缘）时返回 null。
///
/// 纯函数、无副作用，供透视校正与网格变形共用。
RgbaPixel? sampleBilinear(img.Image src, double x, double y) {
  final int w = src.width;
  final int h = src.height;
  if (w == 0 || h == 0) return null;
  if (x < 0 || y < 0 || x > w - 1 || y > h - 1) return null;

  final int x0 = x.floor();
  final int y0 = y.floor();
  final int x1 = math.min(x0 + 1, w - 1);
  final int y1 = math.min(y0 + 1, h - 1);
  final double fx = x - x0;
  final double fy = y - y0;

  final img.Pixel p00 = src.getPixel(x0, y0);
  final img.Pixel p10 = src.getPixel(x1, y0);
  final img.Pixel p01 = src.getPixel(x0, y1);
  final img.Pixel p11 = src.getPixel(x1, y1);

  double mix(double a00, double a10, double a01, double a11) {
    final double top = a00 + (a10 - a00) * fx;
    final double bottom = a01 + (a11 - a01) * fx;
    return top + (bottom - top) * fy;
  }

  // 透明像素的颜色无意义，故先按 alpha 加权再反算，避免与黑边混色。
  final double a00 = p00.a.toDouble(), a10 = p10.a.toDouble();
  final double a01 = p01.a.toDouble(), a11 = p11.a.toDouble();
  final double a = mix(a00, a10, a01, a11);

  double chan(double Function(img.Pixel) get) {
    if (a <= 0) return 0;
    final double v00 = get(p00) * a00;
    final double v10 = get(p10) * a10;
    final double v01 = get(p01) * a01;
    final double v11 = get(p11) * a11;
    return mix(v00, v10, v01, v11) / a;
  }

  return (
    r: chan((img.Pixel p) => p.r.toDouble()).round().clamp(0, 255),
    g: chan((img.Pixel p) => p.g.toDouble()).round().clamp(0, 255),
    b: chan((img.Pixel p) => p.b.toDouble()).round().clamp(0, 255),
    a: a.round().clamp(0, 255),
  );
}

/// 3×3 单应矩阵（行主序），元素 `m[row * 3 + col]`。
///
/// 语义：把**源点**映射到**目标点** —— `dst = H · src`（齐次坐标，最后除以 `w`）。
/// 由 [solveHomography] 解出，用于把拍摄到的衣物四边形「拉正」为矩形。
class Homography {
  /// 9 个元素，行主序。
  final List<double> m;

  const Homography(this.m);

  /// 单位矩阵。
  static const Homography identity = Homography(<double>[
    1, 0, 0, //
    0, 1, 0, //
    0, 0, 1, //
  ]);

  /// 把齐次坐标 (x, y, 1) 变换后反齐次化。
  Keypoint apply(Keypoint p) {
    final double x = m[0] * p.x + m[1] * p.y + m[2];
    final double y = m[3] * p.x + m[4] * p.y + m[5];
    final double w = m[6] * p.x + m[7] * p.y + m[8];
    if (w.abs() < 1e-12) return Keypoint(x, y);
    return Keypoint(x / w, y / w);
  }

  /// 逆矩阵；不可逆时返回 null。
  Homography? inverse() {
    final double a = m[0], b = m[1], c = m[2];
    final double d = m[3], e = m[4], f = m[5];
    final double g = m[6], h = m[7], i = m[8];
    final double det =
        a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g);
    if (det.abs() < 1e-12) return null;
    final double inv = 1 / det;
    return Homography(<double>[
      (e * i - f * h) * inv,
      (c * h - b * i) * inv,
      (b * f - c * e) * inv,
      (f * g - d * i) * inv,
      (a * i - c * g) * inv,
      (c * d - a * f) * inv,
      (d * h - e * g) * inv,
      (b * g - a * h) * inv,
      (a * e - b * d) * inv,
    ]);
  }

  @override
  String toString() => 'Homography(${m.map((double v) => v.toStringAsFixed(4)).join(', ')})';
}

/// 由 4 组对应点求解单应矩阵（DLT + 高斯消元，**纯 Dart，零依赖**）。
///
/// [src] 与 [dst] 必须长度相同且 ≥ 4；取前 4 组。返回 null 表示退化
/// （点共线 / 配置奇异）。
Homography? solveHomography(List<Keypoint> src, List<Keypoint> dst) {
  if (src.length < 4 || dst.length < 4) return null;

  // 8 元线性方程组 A·h = b，h = [h00 h01 h02 h10 h11 h12 h20 h21]ᵀ，h22 = 1。
  final List<List<double>> a = <List<double>>[];
  final List<double> b = <double>[];
  for (int k = 0; k < 4; k++) {
    final double x = src[k].x, y = src[k].y;
    final double u = dst[k].x, v = dst[k].y;
    a.add(<double>[x, y, 1, 0, 0, 0, -u * x, -u * y]);
    b.add(u);
    a.add(<double>[0, 0, 0, x, y, 1, -v * x, -v * y]);
    b.add(v);
  }

  final List<double>? sol = _solveLinear(a, b);
  if (sol == null) return null;
  return Homography(<double>[
    sol[0], sol[1], sol[2], //
    sol[3], sol[4], sol[5], //
    sol[6], sol[7], 1, //
  ]);
}

/// 高斯消元（部分主元）解 n×n 线性方程组；奇异时返回 null。
List<double>? _solveLinear(List<List<double>> aIn, List<double> bIn) {
  final int n = bIn.length;
  final List<List<double>> a = <List<double>>[
    for (final List<double> row in aIn) List<double>.of(row),
  ];
  final List<double> b = List<double>.of(bIn);

  for (int col = 0; col < n; col++) {
    // 选主元。
    int pivot = col;
    double best = a[col][col].abs();
    for (int r = col + 1; r < n; r++) {
      final double v = a[r][col].abs();
      if (v > best) {
        best = v;
        pivot = r;
      }
    }
    if (best < 1e-12) return null;
    if (pivot != col) {
      final List<double> tr = a[pivot];
      a[pivot] = a[col];
      a[col] = tr;
      final double tb = b[pivot];
      b[pivot] = b[col];
      b[col] = tb;
    }
    // 消元。
    for (int r = 0; r < n; r++) {
      if (r == col) continue;
      final double factor = a[r][col] / a[col][col];
      if (factor == 0) continue;
      for (int c = col; c < n; c++) {
        a[r][c] -= factor * a[col][c];
      }
      b[r] -= factor * b[col];
    }
  }

  final List<double> out = List<double>.filled(n, 0);
  for (int i = 0; i < n; i++) {
    if (a[i][i].abs() < 1e-12) return null;
    out[i] = b[i] / a[i][i];
  }
  return out;
}

/// 透视校正：用 [srcQuad]（**像素坐标**的四角，顺时针：左上/右上/右下/左下）
/// 与目标矩形尺寸求解单应矩阵并做透视变换。
///
/// 输出为标准矩形图（[outWidth] × [outHeight]），即「把斜拍/梯形形变的衣物拉正」。
///
/// 采用**反向映射**（对每个目标像素经 H⁻¹ 反查源坐标 + 双线性采样），保证输出
/// 无空洞；源域外的像素填透明（[fillTransparent] 为 false 时填白）。
/// 全部为本地纯计算，零网络。
img.Image warpQuadToRect(
  img.Image src,
  List<Keypoint> srcQuad, {
  required int outWidth,
  required int outHeight,
  bool fillTransparent = true,
}) {
  final double maxX = (outWidth - 1).toDouble();
  final double maxY = (outHeight - 1).toDouble();
  final Homography? h = solveHomography(
    srcQuad,
    <Keypoint>[
      const Keypoint(0, 0),
      Keypoint(maxX, 0),
      Keypoint(maxX, maxY),
      Keypoint(0, maxY),
    ],
  );
  final img.Image out =
      img.Image(width: outWidth, height: outHeight, numChannels: 4);

  if (h == null) {
    // 退化（四角共线）：退化为直接缩放，保证调用方永远拿到一张有效图。
    final img.Image scaled = img.copyResize(
      src,
      width: outWidth,
      height: outHeight,
      interpolation: img.Interpolation.linear,
    );
    return scaled.convert(numChannels: 4);
  }

  final Homography inv = h.inverse() ?? Homography.identity;
  final int bg = fillTransparent ? 0 : 255;

  for (int y = 0; y < outHeight; y++) {
    for (int x = 0; x < outWidth; x++) {
      final Keypoint s = inv.apply(Keypoint(x.toDouble(), y.toDouble()));
      final RgbaPixel? p = sampleBilinear(src, s.x, s.y);
      if (p == null) {
        out.setPixelRgba(x, y, bg, bg, bg, fillTransparent ? 0 : 255);
      } else {
        out.setPixelRgba(x, y, p.r, p.g, p.b, p.a);
      }
    }
  }
  return out;
}

/// 便捷重载：由 [GarmentSkeleton] 的**四角归一化关键点**推导源四边形并拉正。
img.Image warpSkeletonQuadToRect(
  img.Image src,
  GarmentSkeleton skeleton, {
  required int outWidth,
  required int outHeight,
  bool fillTransparent = true,
}) {
  final int w = src.width;
  final int h = src.height;
  final List<Keypoint> quad = <Keypoint>[
    skeleton.topLeft.toPixels(w, h),
    skeleton.topRight.toPixels(w, h),
    skeleton.bottomRight.toPixels(w, h),
    skeleton.bottomLeft.toPixels(w, h),
  ];
  return warpQuadToRect(
    src,
    quad,
    outWidth: outWidth,
    outHeight: outHeight,
    fillTransparent: fillTransparent,
  );
}

/// PNG 字节便捷入口（无需调用方引入 `image` 编解码）。
Uint8List encodePng(img.Image image) => img.encodePng(image);
