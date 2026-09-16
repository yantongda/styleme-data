import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'garment_keypoints.dart';
import 'perspective_correction.dart';

/// 网格列数（水平方向 8 列）。
const int kMeshGridCols = 8;

/// 网格行数（垂直方向 10 行）。
const int kMeshGridRows = 10;

/// MLS 权重正则项，避免控制点与查询点重合时除零。
const double kMlsEps = 1e-6;

/// **移动最小二乘法（MLS）仿射变形**（Schaefer et al., *Image Deformation
/// Using Moving Least Squares*）。
///
/// 给定控制点对应关系 `source[i] → target[i]`，求查询点 [v] 的映射位置：
/// - 权重 `w_i = 1 / (|source_i − v|² + eps)^alpha`（[alpha] 越大变形越「局部」）；
/// - 加权质心 `p* = Σ w p / Σ w`、`q* = Σ w q / Σ w`；
/// - 仿射解 `M = (Σ w q̂ p̂ᵀ)(Σ w p̂ p̂ᵀ)⁻¹`，其中 `p̂ = p − p*`、`q̂ = q − q*`；
/// - `f(v) = M (v − p*) + q*`。
///
/// 纯函数、可单测；控制点少于 2 个时原样返回 [v]。
/// 控制点共线（仿射解不唯一）时降级为纯平移 `q* − p*`。
Keypoint mlsAffine({
  required List<Keypoint> source,
  required List<Keypoint> target,
  required Keypoint v,
  double alpha = 1.0,
}) {
  final int n = math.min(source.length, target.length);
  if (n < 2) return v;

  // 权重。
  final List<double> w = List<double>.filled(n, 0);
  double wSum = 0;
  for (int i = 0; i < n; i++) {
    final double dx = source[i].x - v.x;
    final double dy = source[i].y - v.y;
    final double d2 = dx * dx + dy * dy;
    final double wi = 1 / math.pow(d2 + kMlsEps, alpha);
    w[i] = wi;
    wSum += wi;
  }
  if (wSum <= 0) return v;

  // 加权质心。
  double pxs = 0, pys = 0, qxs = 0, qys = 0;
  for (int i = 0; i < n; i++) {
    pxs += w[i] * source[i].x;
    pys += w[i] * source[i].y;
    qxs += w[i] * target[i].x;
    qys += w[i] * target[i].y;
  }
  final double pStarX = pxs / wSum, pStarY = pys / wSum;
  final double qStarX = qxs / wSum, qStarY = qys / wSum;

  // P = Σ w p̂ p̂ᵀ（对称 2×2），Q = Σ w q̂ p̂ᵀ（2×2）。
  double p00 = 0, p01 = 0, p11 = 0;
  double q00 = 0, q01 = 0, q10 = 0, q11 = 0;
  for (int i = 0; i < n; i++) {
    final double px = source[i].x - pStarX;
    final double py = source[i].y - pStarY;
    final double qx = target[i].x - qStarX;
    final double qy = target[i].y - qStarY;
    p00 += w[i] * px * px;
    p01 += w[i] * px * py;
    p11 += w[i] * py * py;
    // q̂ p̂ᵀ 的第 0 行 / 第 1 行。
    q00 += w[i] * qx * px;
    q01 += w[i] * qx * py;
    q10 += w[i] * qy * px;
    q11 += w[i] * qy * py;
  }

  // P⁻¹（对称）。
  final double det = p00 * p11 - p01 * p01;
  if (det.abs() < 1e-12) {
    // 控制点退化（全部共线，如一整排 y 相同的锚点）：仿射解不唯一。
    // 此时降级为**纯平移** `q* − p*`，而不是放弃变形 —— 这样「锚点整体平移」
    // 这类常见情形仍能得到正确结果（否则整幅图会原样输出）。
    return Keypoint(
      v.x + (qStarX - pStarX),
      v.y + (qStarY - pStarY),
    );
  }
  final double inv = 1 / det;
  final double iP00 = p11 * inv;
  final double iP01 = -p01 * inv;
  final double iP11 = p00 * inv;

  // M = Q · P⁻¹（2×2）。
  final double m00 = q00 * iP00 + q01 * iP01;
  final double m01 = q00 * iP01 + q01 * iP11;
  final double m10 = q10 * iP00 + q11 * iP01;
  final double m11 = q10 * iP01 + q11 * iP11;

  final double dx = v.x - pStarX;
  final double dy = v.y - pStarY;
  return Keypoint(
    m00 * dx + m01 * dy + qStarX,
    m10 * dx + m11 * dy + qStarY,
  );
}

/// 在**输出图域**上按网格顶点建立「反向映射坐标场」。
///
/// 返回 `(cols + 1) × (rows + 1)` 个顶点，每个顶点存该处应当**回采样源图的坐标**。
///
/// 做法：把 [targetAnchors]（衣物在输出图中的落位）当作 MLS 的「源」，
/// 把 [sourceAnchors]（衣物原图的骨架）当作 MLS 的「目标」，从而得到
/// 「输出 → 输入」的反向映射，逐像素采样后**输出无空洞**。
List<Keypoint> buildReverseWarpField({
  required List<Keypoint> sourceAnchors,
  required List<Keypoint> targetAnchors,
  required int outWidth,
  required int outHeight,
  int cols = kMeshGridCols,
  int rows = kMeshGridRows,
  double alpha = 1.0,
}) {
  final List<Keypoint> field = <Keypoint>[];
  final double stepX = cols == 0 ? 0 : (outWidth - 1) / cols;
  final double stepY = rows == 0 ? 0 : (outHeight - 1) / rows;
  for (int j = 0; j <= rows; j++) {
    for (int i = 0; i <= cols; i++) {
      final Keypoint v = Keypoint(i * stepX, j * stepY);
      field.add(
        mlsAffine(
          source: targetAnchors,
          target: sourceAnchors,
          v: v,
          alpha: alpha,
        ),
      );
    }
  }
  return field;
}

/// 网格变形核心（**同步、纯计算**，便于单测）。
///
/// 输入衣物标准图 + 源骨架锚点 + 目标 POSE 锚点（均为**像素坐标**），
/// 输出变形后的图像：
/// 1. [buildReverseWarpField] 在 8×10 网格顶点上算出反向映射；
/// 2. 每个输出像素对其所在网格单元的 4 个顶点做**双线性插值**，得到回采样点；
/// 3. 双线性采样源图；域外填透明。
///
/// 复杂度 O(W·H)，与锚点数量无关 —— 这是「手机上实时变形」的关键。
img.Image warpMeshCore({
  required img.Image source,
  required List<Keypoint> sourceAnchors,
  required List<Keypoint> targetAnchors,
  required int outWidth,
  required int outHeight,
  int cols = kMeshGridCols,
  int rows = kMeshGridRows,
  double alpha = 1.0,
}) {
  final img.Image out =
      img.Image(width: outWidth, height: outHeight, numChannels: 4);
  if (sourceAnchors.length < 2 || targetAnchors.length < 2) {
    // 控制点不足：原样缩放输出，保证调用方拿到有效图。
    return img
        .copyResize(
          source,
          width: outWidth,
          height: outHeight,
          interpolation: img.Interpolation.linear,
        )
        .convert(numChannels: 4);
  }

  final List<Keypoint> field = buildReverseWarpField(
    sourceAnchors: sourceAnchors,
    targetAnchors: targetAnchors,
    outWidth: outWidth,
    outHeight: outHeight,
    cols: cols,
    rows: rows,
    alpha: alpha,
  );

  final int stride = cols + 1;
  final double stepX = cols == 0 ? 0 : (outWidth - 1) / cols;
  final double stepY = rows == 0 ? 0 : (outHeight - 1) / rows;

  for (int y = 0; y < outHeight; y++) {
    // 所在网格行与行内权重。
    final double gy = stepY <= 0 ? 0 : y / stepY;
    int j = gy.floor();
    if (j >= rows) j = rows - 1;
    if (j < 0) j = 0;
    final double fy = (gy - j).clamp(0.0, 1.0);

    for (int x = 0; x < outWidth; x++) {
      final double gx = stepX <= 0 ? 0 : x / stepX;
      int i = gx.floor();
      if (i >= cols) i = cols - 1;
      if (i < 0) i = 0;
      final double fx = (gx - i).clamp(0.0, 1.0);

      final Keypoint v00 = field[j * stride + i];
      final Keypoint v10 = field[j * stride + i + 1];
      final Keypoint v01 = field[(j + 1) * stride + i];
      final Keypoint v11 = field[(j + 1) * stride + i + 1];

      final double sx = _bilerp(v00.x, v10.x, v01.x, v11.x, fx, fy);
      final double sy = _bilerp(v00.y, v10.y, v01.y, v11.y, fx, fy);

      final RgbaPixel? p = sampleBilinear(source, sx, sy);
      if (p == null) {
        out.setPixelRgba(x, y, 0, 0, 0, 0);
      } else {
        out.setPixelRgba(x, y, p.r, p.g, p.b, p.a);
      }
    }
  }
  return out;
}

double _bilerp(
  double a00,
  double a10,
  double a01,
  double a11,
  double fx,
  double fy,
) {
  final double top = a00 + (a10 - a00) * fx;
  final double bottom = a01 + (a11 - a01) * fx;
  return top + (bottom - top) * fy;
}

// ==================== isolate 入口（不阻塞 UI） ====================

/// isolate 消息（全部为可跨 isolate 传输的原始类型）。
typedef WarpMeshMessage = ({
  Uint8List sourcePng,
  List<double> sourceAnchors,
  List<double> targetAnchors,
  int outWidth,
  int outHeight,
  int cols,
  int rows,
  double alpha,
});

/// 在**后台 isolate** 中执行网格变形，返回变形后的 PNG 字节。
///
/// 锚点以归一化坐标（0~1）传入，函数内按各自图像尺寸换算为像素：
/// - 源锚点按**源图**尺寸换算；
/// - 目标锚点按**输出图**尺寸（[outWidth] × [outHeight]）换算。
///
/// 全部本地计算，零网络；大图（如 800×1066）也不会阻塞 UI。
Future<Uint8List> warpMeshToPosePng({
  required Uint8List sourcePng,
  required List<Keypoint> sourceAnchors,
  required List<Keypoint> targetAnchors,
  required int outWidth,
  required int outHeight,
  int cols = kMeshGridCols,
  int rows = kMeshGridRows,
  double alpha = 1.0,
}) {
  return compute<WarpMeshMessage, Uint8List>(_warpMeshInIsolate, (
    sourcePng: sourcePng,
    sourceAnchors: _flatten(sourceAnchors),
    targetAnchors: _flatten(targetAnchors),
    outWidth: outWidth,
    outHeight: outHeight,
    cols: cols,
    rows: rows,
    alpha: alpha,
  ));
}

List<double> _flatten(List<Keypoint> points) => <double>[
      for (final Keypoint p in points) ...<double>[p.x, p.y],
    ];

List<Keypoint> _unflatten(List<double> flat) => <Keypoint>[
      for (int i = 0; i + 1 < flat.length; i += 2) Keypoint(flat[i], flat[i + 1]),
    ];

Uint8List _warpMeshInIsolate(WarpMeshMessage msg) {
  final img.Image? source = img.decodeImage(msg.sourcePng);
  if (source == null) return msg.sourcePng;

  final List<Keypoint> srcAnchors = _unflatten(msg.sourceAnchors)
      .map((Keypoint p) => p.toPixels(source.width, source.height))
      .toList();
  final List<Keypoint> dstAnchors = _unflatten(msg.targetAnchors)
      .map((Keypoint p) => p.toPixels(msg.outWidth, msg.outHeight))
      .toList();

  final img.Image warped = warpMeshCore(
    source: source,
    sourceAnchors: srcAnchors,
    targetAnchors: dstAnchors,
    outWidth: msg.outWidth,
    outHeight: msg.outHeight,
    cols: msg.cols,
    rows: msg.rows,
    alpha: msg.alpha,
  );
  return img.encodePng(warped);
}
