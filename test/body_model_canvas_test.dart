import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/body_metrics.dart';
import 'package:styleme/services/fit_calculator.dart';
import 'package:styleme/widgets/body_model_canvas.dart';

/// [garmentRectsFor] 试穿贴图摆放测试（**纯几何、无 DB / 无图片依赖**）。
///
/// 覆盖合并后从旧 `parametric_tryon_preview` 移植进来的能力：
/// 1. 上装锚 HPS、裤装锚腰线（主体顶边落点）；
/// 2. 归一化图（带透明留边）的覆盖率补偿 —— 矩形放大后主体才是真实尺寸；
/// 3. 原始照片**不得**被补偿（否则错误放大 1.5 倍）；
/// 4. 鞋：左右两只、底边贴地、中轴与人体绘制器的双腿一致；
/// 5. 配饰：按子分类映射到头 / 眼 / 腰 / 髋侧。
void main() {
  final BodyMetrics metrics = BodyMetrics.typical(165);
  final BodyGeometry geo =
      BodyGeometry.fit(metrics, const Size(300, 600));

  GarmentLayer layer({
    required String category,
    FitGarmentType type = FitGarmentType.top,
    double lengthCm = 68,
    double widthCm = 52,
    String subcategory = '',
    bool normalized = false,
  }) =>
      GarmentLayer(
        type: type,
        lengthCm: lengthCm,
        widthCm: widthCm,
        category: category,
        subcategory: subcategory,
        imagePath: 'x.png',
        isNormalized: normalized,
      );

  group('躯干类锚点', () {
    test('上装：主体顶边落在 HPS，矩形为真实占地（宽×长）', () {
      final Rect r =
          garmentRectsFor(layer(category: 'top'), geo).single;
      expect(r.center.dx, closeTo(geo.centerX, 0.001));
      expect(r.top, closeTo(geo.hpsY, 0.001));
      // 原始照片：矩形 = 真实占地 52×68cm（不再用正方形框，否则窄长衣物会铺满画布）。
      expect(r.width, closeTo(geo.len(52), 0.001));
      expect(r.height, closeTo(geo.len(68), 0.001));
    });

    test('裤装：主体顶边落在腰线', () {
      final Rect r = garmentRectsFor(
        layer(
          category: 'bottom',
          type: FitGarmentType.pant,
          lengthCm: 100,
          widthCm: 40,
        ),
        geo,
      ).single;
      expect(r.top, closeTo(geo.waistY, 0.001));
      expect(r.center.dx, closeTo(geo.centerX, 0.001));
      // 牛仔裤 40×100cm：宽度只占 40cm，不应横向铺开。
      expect(r.width, closeTo(geo.len(40), 0.001));
      expect(r.height, closeTo(geo.len(100), 0.001));
    });

    test('连衣裙：走 HPS 锚点，矩形取裙长 / 裙宽', () {
      final Rect r = garmentRectsFor(
        layer(
          category: 'top',
          type: FitGarmentType.dress,
          lengthCm: 95,
          widthCm: 55,
        ),
        geo,
      ).single;
      expect(r.top, closeTo(geo.hpsY, 0.001));
      expect(r.height, closeTo(geo.len(95), 0.001));
      expect(r.width, closeTo(geo.len(55), 0.001));
    });
  });

  group('归一化图覆盖率补偿', () {
    test('归一化图矩形放大 1.5 倍，使主体回到真实长边', () {
      final GarmentLayer plain = layer(category: 'top');
      final GarmentLayer normalized = layer(category: 'top', normalized: true);

      final Rect rp = garmentRectsFor(plain, geo).single;
      final Rect rn = garmentRectsFor(normalized, geo).single;

      final double trueLongEdge = math.max(rp.width, rp.height);
      // 归一化图是正方形透明画布（主体只占 2/3），故贴图框取正方形并放大。
      expect(rn.width, closeTo(rn.height, 0.001));
      expect(rn.width, closeTo(trueLongEdge * kCoverageCompensation, 0.001));
      // 主体（占归一化图 1/1.5）还原后 = 真实长边 —— 补偿的目的。
      expect(rn.width / kCoverageCompensation, closeTo(trueLongEdge, 0.001));
      expect(rn.width, greaterThan(rp.width));
    });

    test('原始照片不被补偿（矩形保持真实占地，绝不放大成正方形）', () {
      final Rect r = garmentRectsFor(layer(category: 'top'), geo).single;
      expect(r.width, closeTo(geo.len(52), 0.001));
      expect(r.height, closeTo(geo.len(68), 0.001));
      // 早期版本用正方形放大框绘制，让窄长衣物铺满画布并遮住人体；此处锁死回归。
      expect(r.width, isNot(closeTo(r.height, 0.5)));
    });

    test('补偿后主体中心与锚点关系不变（顶边仍贴锚点）', () {
      final Rect r =
          garmentRectsFor(layer(category: 'top', normalized: true), geo).single;
      final double subjectH = geo.len(68);
      // 矩形放大后，主体仍居中于矩形；主体顶边 = 中心 − 主体高/2 = 锚点。
      final double subjectTop = r.center.dy - subjectH / 2;
      expect(subjectTop, closeTo(geo.hpsY, 0.001));
    });
  });

  group('鞋：两只并排贴地', () {
    test('返回左右两只，底边贴地，中轴与人体双腿一致', () {
      final List<Rect> rects =
          garmentRectsFor(layer(category: 'shoes', lengthCm: 0), geo);
      expect(rects, hasLength(2));

      final double legOffset = geo.hipHalf * kLegOffsetRatio;
      expect(rects[0].center.dx, closeTo(geo.centerX - legOffset, 0.001));
      expect(rects[1].center.dx, closeTo(geo.centerX + legOffset, 0.001));

      for (final Rect r in rects) {
        expect(r.bottom, closeTo(geo.floorY, 0.001), reason: '鞋底必须贴地');
        expect(r.width, greaterThan(0));
        expect(r.height, greaterThan(0));
      }
    });

    test('左右对称于身体中轴', () {
      final List<Rect> rects =
          garmentRectsFor(layer(category: 'shoes', lengthCm: 0), geo);
      expect(rects[0].center.dx + rects[1].center.dx,
          closeTo(geo.centerX * 2, 0.001));
      expect(rects[0].width, closeTo(rects[1].width, 0.001));
    });
  });

  group('配饰：按子分类映射到身体部位', () {
    double centerYOf(String sub) => garmentRectsFor(
          layer(category: 'accessory', subcategory: sub, lengthCm: 0),
          geo,
        ).single.center.dy;

    test('帽子在头顶附近（高于眼镜）', () {
      expect(centerYOf('hat'), lessThan(centerYOf('glasses')));
      expect(centerYOf('hat'), greaterThan(geo.headTopY - geo.len(20)));
    });

    test('眼镜在头部中心', () {
      expect(centerYOf('glasses'), closeTo(geo.headCenterY, 1.0));
    });

    test('腰带落在腰线', () {
      expect(centerYOf('belt'), closeTo(geo.waistY, 1.0));
    });

    test('围巾在颈肩之间（下巴以下、肩线以上）', () {
      final double y = centerYOf('scarf');
      expect(y, greaterThan(geo.chinY));
      expect(y, lessThan(geo.shoulderY));
    });

    test('包在髋侧（偏向中轴一侧，不在正中央）', () {
      final Rect r = garmentRectsFor(
        layer(category: 'accessory', subcategory: 'bag', lengthCm: 0),
        geo,
      ).single;
      expect(r.center.dx, greaterThan(geo.centerX));
      expect(r.center.dy, closeTo(geo.hipY, 1.0));
    });

    test('未知配饰兜底落在胸线，且不抛异常', () {
      expect(centerYOf('unknown_thing'), closeTo(geo.bustY, 1.0));
    });
  });

  test('身高越高，固定衣长的上装衣摆离地越高（衣长判断的几何基础）', () {
    final BodyGeometry short =
        BodyGeometry.fit(BodyMetrics.typical(155), const Size(300, 600));
    final BodyGeometry tall =
        BodyGeometry.fit(BodyMetrics.typical(190), const Size(300, 600));

    final Rect rs = garmentRectsFor(layer(category: 'top'), short).single;
    final Rect rt = garmentRectsFor(layer(category: 'top'), tall).single;

    // 像素尺度由**画布**决定（kCanvasHeightCm / kCanvasWidthCm），与人身高无关，
    // 故同一件衣服的像素尺寸不变。
    expect(rt.width, closeTo(rs.width, 0.001));
    // 但 HPS 随身高升高 → 贴图整体上移，衣摆离地更高（相对身体更短）。
    expect(rt.top, lessThan(rs.top));
    expect(rt.bottom, lessThan(rs.bottom));
    // 以「衣长 / 身高像素」衡量的相对比例确实随身高下降。
    expect(
      rt.height / tall.len(190),
      lessThan(rs.height / short.len(155)),
    );
  });
}
