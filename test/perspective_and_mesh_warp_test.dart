import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:styleme/services/garment_keypoints.dart';
import 'package:styleme/services/mesh_warp.dart';
import 'package:styleme/services/perspective_correction.dart';

/// 透视校正（单应矩阵 + 反向映射）与网格变形（MLS + 8×10 网格）测试。
///
/// 全部为**纯 Dart 数值验证**：用可预期的合成图（水平渐变 / 白色竖条）断言
/// 变换后的像素位置与取值，而不是「跑通即过」。
void main() {
  /// 水平渐变图：R = x * 2（G=B=0，A=255），便于按颜色反查源坐标。
  img.Image gradient(int w, int h) {
    final img.Image im = img.Image(width: w, height: h, numChannels: 4);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        im.setPixelRgba(x, y, (x * 2).clamp(0, 255), 0, 0, 255);
      }
    }
    return im;
  }

  /// 黑色不透明图 + 指定列上的白色竖条。
  img.Image stripe(int w, int h, int stripeX) {
    final img.Image im = img.Image(width: w, height: h, numChannels: 4);
    img.fill(im, color: img.ColorRgba8(0, 0, 0, 255));
    for (int y = 0; y < h; y++) {
      im.setPixelRgba(stripeX, y, 255, 255, 255, 255);
    }
    return im;
  }

  group('单应矩阵求解', () {
    const List<Keypoint> unit = <Keypoint>[
      Keypoint(0, 0),
      Keypoint(1, 0),
      Keypoint(1, 1),
      Keypoint(0, 1),
    ];

    test('相同四角 → 近似单位矩阵', () {
      final Homography? h = solveHomography(unit, unit);
      expect(h, isNotNull);
      final Keypoint p = h!.apply(const Keypoint(0.3, 0.7));
      expect(p.x, closeTo(0.3, 1e-6));
      expect(p.y, closeTo(0.7, 1e-6));
    });

    test('四角一一映射（含透视形变）', () {
      // 上边内收的梯形 → 单位正方形（典型「俯拍梯形」）。
      const List<Keypoint> quad = <Keypoint>[
        Keypoint(0.2, 0.0),
        Keypoint(0.8, 0.0),
        Keypoint(1.0, 1.0),
        Keypoint(0.0, 1.0),
      ];
      final Homography? h = solveHomography(quad, unit);
      expect(h, isNotNull);
      for (int i = 0; i < 4; i++) {
        final Keypoint got = h!.apply(quad[i]);
        expect(got.x, closeTo(unit[i].x, 1e-6));
        expect(got.y, closeTo(unit[i].y, 1e-6));
      }
    });

    test('逆矩阵可还原原点', () {
      const List<Keypoint> quad = <Keypoint>[
        Keypoint(0.2, 0.0),
        Keypoint(0.8, 0.0),
        Keypoint(1.0, 1.0),
        Keypoint(0.0, 1.0),
      ];
      final Homography h = solveHomography(quad, unit)!;
      final Homography inv = h.inverse()!;
      const Keypoint p = Keypoint(0.37, 0.62);
      final Keypoint back = inv.apply(h.apply(p));
      expect(back.x, closeTo(p.x, 1e-6));
      expect(back.y, closeTo(p.y, 1e-6));
    });

    test('共线四点 → null（退化不崩）', () {
      const List<Keypoint> line = <Keypoint>[
        Keypoint(0, 0),
        Keypoint(1, 1),
        Keypoint(2, 2),
        Keypoint(3, 3),
      ];
      expect(solveHomography(line, unit), isNull);
    });

    test('少于 4 组对应点 → null', () {
      expect(
        solveHomography(
          const <Keypoint>[Keypoint(0, 0), Keypoint(1, 1)],
          const <Keypoint>[Keypoint(0, 0), Keypoint(1, 1)],
        ),
        isNull,
      );
    });
  });

  group('透视校正（warpQuadToRect）', () {
    test('四角 = 整图四角时近似原图（渐变可反查坐标）', () {
      final img.Image src = gradient(100, 100);
      final img.Image out = warpQuadToRect(
        src,
        const <Keypoint>[
          Keypoint(0, 0),
          Keypoint(99, 0),
          Keypoint(99, 99),
          Keypoint(0, 99),
        ],
        outWidth: 100,
        outHeight: 100,
      );
      expect(out.width, 100);
      expect(out.getPixel(0, 0).r.toInt(), closeTo(0, 4));
      expect(out.getPixel(50, 50).r.toInt(), closeTo(100, 8));
      expect(out.getPixel(99, 0).r.toInt(), closeTo(198, 8));
    });

    test('梯形「拉正」：输出左上采样自源图 (20,0)', () {
      final img.Image src = gradient(100, 100);
      final img.Image out = warpQuadToRect(
        src,
        const <Keypoint>[
          Keypoint(20, 0),
          Keypoint(80, 0),
          Keypoint(99, 99),
          Keypoint(0, 99),
        ],
        outWidth: 100,
        outHeight: 100,
      );
      // 源图 R = 2x → 左上对应 x=20 → R≈40；右上对应 x=80 → R≈160。
      expect(out.getPixel(0, 0).r.toInt(), closeTo(40, 10));
      expect(out.getPixel(99, 0).r.toInt(), closeTo(160, 10));
      // 下边保持原状：右下 ≈ 198。
      expect(out.getPixel(99, 99).r.toInt(), closeTo(198, 8));
    });

    test('源域外像素填透明', () {
      final img.Image src = gradient(100, 100);
      final img.Image out = warpQuadToRect(
        src,
        const <Keypoint>[
          Keypoint(-20, 0),
          Keypoint(120, 0),
          Keypoint(120, 99),
          Keypoint(-20, 99),
        ],
        outWidth: 100,
        outHeight: 100,
      );
      // 左右边缘超出源图 → 透明。
      expect(out.getPixel(0, 50).a.toInt(), 0);
      expect(out.getPixel(99, 50).a.toInt(), 0);
      // 中间仍在源图内 → 不透明。
      expect(out.getPixel(50, 50).a.toInt(), 255);
    });

    test('fillTransparent=false 时域外填白', () {
      final img.Image src = gradient(100, 100);
      final img.Image out = warpQuadToRect(
        src,
        const <Keypoint>[
          Keypoint(-20, 0),
          Keypoint(120, 0),
          Keypoint(120, 99),
          Keypoint(-20, 99),
        ],
        outWidth: 100,
        outHeight: 100,
        fillTransparent: false,
      );
      expect(out.getPixel(0, 50).r.toInt(), 255);
      expect(out.getPixel(0, 50).a.toInt(), 255);
    });

    test('退化四角（共线）→ 退化为缩放，仍返回有效图', () {
      final img.Image src = gradient(50, 50);
      final img.Image out = warpQuadToRect(
        src,
        const <Keypoint>[
          Keypoint(0, 0),
          Keypoint(1, 1),
          Keypoint(2, 2),
          Keypoint(3, 3),
        ],
        outWidth: 30,
        outHeight: 40,
      );
      expect(out.width, 30);
      expect(out.height, 40);
    });
  });

  group('MLS 仿射变形', () {
    test('源与目标重合 → 恒等映射', () {
      const List<Keypoint> pts = <Keypoint>[
        Keypoint(10, 10),
        Keypoint(90, 20),
        Keypoint(50, 90),
      ];
      const Keypoint v = Keypoint(33, 44);
      final Keypoint f = mlsAffine(source: pts, target: pts, v: v);
      expect(f.x, closeTo(v.x, 1e-6));
      expect(f.y, closeTo(v.y, 1e-6));
    });

    test('控制点整体平移 → 任意点同样平移（仿射精确性）', () {
      const List<Keypoint> src = <Keypoint>[
        Keypoint(0, 0),
        Keypoint(100, 0),
      ];
      const List<Keypoint> dst = <Keypoint>[
        Keypoint(20, 0),
        Keypoint(120, 0),
      ];
      final Keypoint f =
          mlsAffine(source: src, target: dst, v: const Keypoint(50, 50));
      expect(f.x, closeTo(70, 1e-6));
      expect(f.y, closeTo(50, 1e-6));
    });

    test('控制点不足 2 个 → 原样返回', () {
      final Keypoint f = mlsAffine(
        source: const <Keypoint>[Keypoint(0, 0)],
        target: const <Keypoint>[Keypoint(5, 5)],
        v: const Keypoint(3, 3),
      );
      expect(f, const Keypoint(3, 3));
    });
  });

  group('网格变形（warpMeshCore）', () {
    test('整体平移：白色竖条随锚点移动', () {
      final img.Image src = stripe(100, 100, 40);
      final img.Image out = warpMeshCore(
        source: src,
        sourceAnchors: const <Keypoint>[Keypoint(0, 0), Keypoint(100, 100)],
        targetAnchors: const <Keypoint>[Keypoint(20, 0), Keypoint(120, 100)],
        outWidth: 100,
        outHeight: 100,
      );
      // 原竖条在 x=40 → 平移 +20 后应在 x≈60。
      int brightestColumn = -1;
      double best = -1;
      for (int x = 0; x < 100; x++) {
        final double v = out.getPixel(x, 50).r.toDouble();
        if (v > best) {
          best = v;
          brightestColumn = x;
        }
      }
      expect(brightestColumn, closeTo(60, 2));
      expect(out.getPixel(40, 50).r.toInt(), lessThan(60));
    });

    test('反向映射坐标场尺寸 = (cols+1)×(rows+1)', () {
      final List<Keypoint> field = buildReverseWarpField(
        sourceAnchors: const <Keypoint>[Keypoint(0, 0), Keypoint(1, 1)],
        targetAnchors: const <Keypoint>[Keypoint(0, 0), Keypoint(1, 1)],
        outWidth: 100,
        outHeight: 100,
        cols: 8,
        rows: 10,
      );
      expect(field, hasLength((8 + 1) * (10 + 1)));
    });

    test('恒等锚点 → 坐标场各顶点等于自身位置', () {
      final List<Keypoint> field = buildReverseWarpField(
        sourceAnchors: const <Keypoint>[Keypoint(0, 0), Keypoint(99, 99)],
        targetAnchors: const <Keypoint>[Keypoint(0, 0), Keypoint(99, 99)],
        outWidth: 100,
        outHeight: 100,
        cols: 8,
        rows: 10,
      );
      // 第 0 个顶点 = (0,0)；最后一个 = (99,99)。
      expect(field.first.x, closeTo(0, 1e-6));
      expect(field.last.y, closeTo(99, 1e-6));
      // 中间某点应落在网格位置上。
      const int stride = 9;
      final Keypoint v = field[5 * stride + 4]; // (4,5) 顶点
      expect(v.x, closeTo(4 * 99 / 8, 1e-6));
      expect(v.y, closeTo(5 * 99 / 10, 1e-6));
    });

    test('锚点不足 → 退化为缩放，仍返回目标尺寸', () {
      final img.Image src = stripe(80, 60, 20);
      final img.Image out = warpMeshCore(
        source: src,
        sourceAnchors: const <Keypoint>[Keypoint(0, 0)],
        targetAnchors: const <Keypoint>[Keypoint(0, 0)],
        outWidth: 40,
        outHeight: 30,
      );
      expect(out.width, 40);
      expect(out.height, 30);
    });

    test('大位移导致采样出域 → 透明（不崩、不留垃圾像素）', () {
      final img.Image src = stripe(50, 50, 10);
      final img.Image out = warpMeshCore(
        source: src,
        sourceAnchors: const <Keypoint>[Keypoint(-100, 0), Keypoint(-100, 50)],
        targetAnchors: const <Keypoint>[Keypoint(0, 0), Keypoint(0, 50)],
        outWidth: 50,
        outHeight: 50,
      );
      expect(out.width, 50);
      // 采样点全部落在源图左侧域外 → 全透明。
      int opaque = 0;
      for (int y = 0; y < 50; y++) {
        for (int x = 0; x < 50; x++) {
          if (out.getPixel(x, y).a.toInt() > 0) opaque++;
        }
      }
      expect(opaque, 0);
    });

    test('网格行数多于像素行数时仍不越界（极端退化参数）', () {
      final img.Image src = stripe(8, 8, 3);
      final img.Image out = warpMeshCore(
        source: src,
        sourceAnchors: const <Keypoint>[Keypoint(0, 0), Keypoint(8, 8)],
        targetAnchors: const <Keypoint>[Keypoint(0, 0), Keypoint(8, 8)],
        outWidth: 8,
        outHeight: 8,
        cols: 8,
        rows: 10,
      );
      expect(out.width, 8);
      expect(out.height, 8);
    });
  });

  group('isolate 入口', () {
    test('warpMeshToPosePng 返回可解码 PNG，尺寸正确', () async {
      final img.Image src = stripe(60, 60, 20);
      final Uint8List png = img.encodePng(src);

      // 非共线的 3 点（三角形）→ 仿射解唯一，可还原缩放：
      // 源 60×60 → 输出 80×90，故 x 缩放 80/60、y 缩放 90/60。
      final Uint8List outBytes = await warpMeshToPosePng(
        sourcePng: png,
        sourceAnchors: const <Keypoint>[
          Keypoint(0, 0),
          Keypoint(1, 0),
          Keypoint(0, 1),
        ],
        targetAnchors: const <Keypoint>[
          Keypoint(0, 0),
          Keypoint(1, 0),
          Keypoint(0, 1),
        ],
        outWidth: 80,
        outHeight: 90,
      );

      final img.Image? decoded = img.decodeImage(outBytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 80);
      expect(decoded.height, 90);
      // 恒等变形下竖条应仍在原位（按比例：20/60 * 80 ≈ 26.7）。
      int best = -1;
      double bestV = -1;
      for (int x = 0; x < 80; x++) {
        final double v = decoded.getPixel(x, 45).r.toDouble();
        if (v > bestV) {
          bestV = v;
          best = x;
        }
      }
      expect(best, closeTo(26.7, 3));
    });
  });

  test('sampleBilinear：域外返回 null，域内插值合理', () {
    final img.Image src = gradient(10, 10);
    expect(sampleBilinear(src, -0.1, 0), isNull);
    expect(sampleBilinear(src, 0, 20), isNull);
    final RgbaPixel? p = sampleBilinear(src, 4, 4);
    expect(p, isNotNull);
    expect(p!.r, closeTo(8, 2)); // R = 2x → x=4 → 8。
    expect(p.a, 255);
  });

  test('渐变取值单调（确认采样方向未翻转）', () {
    final img.Image src = gradient(50, 10);
    final int left = src.getPixel(0, 5).r.toInt();
    final int right = src.getPixel(49, 5).r.toInt();
    expect(right, greaterThan(left));
    expect(math.max(left, right), lessThanOrEqualTo(255));
  });
}
