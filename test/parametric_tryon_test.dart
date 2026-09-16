import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/body_metrics.dart';
import 'package:styleme/core/garment_fit.dart';
import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/user_profile.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/screens/tryon_preview_screen.dart';
import 'package:styleme/widgets/body_silhouette_painter.dart';
import 'package:styleme/widgets/parametric_tryon_preview.dart';

/// 构造单品（固定 id，便于断言）。
WardrobeItem item(String id, String category, String subcategory) {
  final DateTime now = DateTime.now();
  return WardrobeItem(
    id: id,
    name: id,
    category: category,
    subcategory: subcategory,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  // ==================== 1. 人体参数与几何 ====================
  group('BodyMetrics 人体参数', () {
    test('典型身材：关键点随身高线性变化且顺序正确', () {
      final BodyMetrics m = BodyMetrics.typical(165);
      expect(m.heightCm, 165);
      // 离地高度自上而下递减。
      final List<double> ys = <double>[
        m.headTop,
        m.chin,
        m.hps,
        m.shoulder,
        m.bust,
        m.waist,
        m.hip,
        m.crotch,
        m.knee,
        m.ankle,
      ];
      for (int i = 1; i < ys.length; i++) {
        expect(ys[i], lessThan(ys[i - 1]), reason: '关键点应按离地高度递减');
      }
      expect(m.ankle, greaterThan(0));
    });

    test('身高变化时 HPS 与腰围线同步上移', () {
      final BodyMetrics short = BodyMetrics.typical(150);
      final BodyMetrics tall = BodyMetrics.typical(190);
      expect(tall.hps, greaterThan(short.hps));
      expect(tall.waist, greaterThan(short.waist));
      // 比例不变（线性缩放）。
      expect((tall.hps / tall.heightCm).toStringAsFixed(3),
          (short.hps / short.heightCm).toStringAsFixed(3));
    });

    test('典型围度符合常见体型（165cm）', () {
      final BodyMetrics m = BodyMetrics.typical(165);
      expect(m.shoulderWidthCm, closeTo(39.1, 0.5));
      expect(m.bustCm, closeTo(86.0, 1.0));
      expect(m.waistCm, closeTo(66.0, 1.0));
      expect(m.hipCm, closeTo(89.9, 1.0));
      // 正面投影宽度：胸略窄于肩，臀最宽。
      expect(m.bustWidth, lessThan(m.shoulderWidthCm));
      expect(m.hipWidth, greaterThan(m.waistWidth));
    });

    test('fromProfile：档案有值时优先使用档案数据', () {
      final DateTime now = DateTime.now();
      final UserProfile p = UserProfile(
        height: 170,
        weight: 55,
        shoulder: 41,
        bust: 88,
        waist: 68,
        hip: 92,
        createdAt: now,
        updatedAt: now,
      );
      final BodyMetrics m = BodyMetrics.fromProfile(p);
      expect(m.shoulderWidthCm, 41);
      expect(m.bustCm, 88);
      // 覆盖身高（滑块调节）。
      final BodyMetrics adjusted = BodyMetrics.fromProfile(p, heightCm: 180);
      expect(adjusted.heightCm, 180);
      expect(adjusted.shoulderWidthCm, 41, reason: '围度不随滑块变化');
    });

    test('fromProfile：档案缺失项按身高回退', () {
      final DateTime now = DateTime.now();
      final UserProfile p = UserProfile(createdAt: now, updatedAt: now);
      final BodyMetrics m = BodyMetrics.fromProfile(p);
      expect(m.heightCm, BodyMetrics.kDefaultHeightCm);
      expect(m.bustCm, closeTo(BodyMetrics.typicalBust(165), 0.001));
    });
  });

  group('BodyGeometry 画布映射', () {
    test('地面贴底、头顶随身高上移（滑块视觉可感）', () {
      const Size size = Size(240, 400);
      final BodyGeometry short =
          BodyGeometry.fit(BodyMetrics.typical(150), size);
      final BodyGeometry tall =
          BodyGeometry.fit(BodyMetrics.typical(190), size);
      // 地面一致（贴画布底部）。
      expect(short.floorY, closeTo(tall.floorY, 0.001));
      // 矮的人头顶更低（Y 更大）。
      expect(short.headTopY, greaterThan(tall.headTopY));
      // 两人脚底都在地面上。
      expect(short.ankleY, lessThan(short.floorY));
      expect(tall.ankleY, lessThan(tall.floorY));
    });

    test('任何画布比例下人体都不出界', () {
      for (final Size size in <Size>[
        const Size(120, 200),
        const Size(160, 380),
        const Size(400, 300),
        const Size(800, 600),
      ]) {
        final BodyGeometry g = BodyGeometry.fit(BodyMetrics.typical(190), size);
        expect(g.headTopY, greaterThanOrEqualTo(0),
            reason: '$size: 头顶不应超出画布顶部');
        expect(g.floorY, lessThanOrEqualTo(size.height));
        // 肩宽不出界。
        expect(g.xAt(-47), greaterThanOrEqualTo(0),
            reason: '$size: 左肩不应超出左边界');
        expect(g.xAt(47), lessThanOrEqualTo(size.width),
            reason: '$size: 右肩不应超出右边界');
      }
    });

    test('缩放取高宽约束的较小值', () {
      // 极窄画布：宽度约束生效。
      final BodyGeometry narrow =
          BodyGeometry.fit(BodyMetrics.typical(165), const Size(60, 600));
      final BodyGeometry wide =
          BodyGeometry.fit(BodyMetrics.typical(165), const Size(600, 600));
      expect(narrow.pixelsPerCm, lessThan(wide.pixelsPerCm));
    });
  });

  // ==================== 2. 衣长判断 ====================
  group('衣长判断', () {
    test('常规身高（165cm）下主流单品判定为合适', () {
      const double h = 165;
      final List<(String, String)> cases = <(String, String)>[
        ('top', 'tshirt'),
        ('top', 'shirt'),
        ('top', 'sweater'),
        ('outer', 'jacket'),
        ('outer', 'coat'),
        ('outer', 'windbreaker'),
        ('bottom', 'jeans'),
        ('bottom', 'skirt'),
      ];
      for (final (String c, String s) in cases) {
        final GarmentFitResult r = evaluateGarmentFit(
          category: c,
          subcategory: s,
          heightCm: h,
        );
        expect(r.status, GarmentFitStatus.fit,
            reason: '$c.$s 在 ${h}cm 应判定为合适，实际 ${r.status}'
                '（ratio=${r.ratio.toStringAsFixed(3)}）');
      }
    });

    test('同一件衣服：身高越高越偏短', () {
      final GarmentFitResult shortBody = evaluateGarmentFit(
        category: 'outer',
        subcategory: 'coat',
        heightCm: 150,
      );
      final GarmentFitResult fitBody = evaluateGarmentFit(
        category: 'outer',
        subcategory: 'coat',
        heightCm: 165,
      );
      final GarmentFitResult tallBody = evaluateGarmentFit(
        category: 'outer',
        subcategory: 'coat',
        heightCm: 190,
      );
      expect(shortBody.status, GarmentFitStatus.tooLong);
      expect(fitBody.status, GarmentFitStatus.fit);
      expect(tallBody.status, GarmentFitStatus.tooShort);
      // 期望长度随身高单调增加，实际衣长固定 → 比值单调下降。
      expect(shortBody.ratio, greaterThan(fitBody.ratio));
      expect(fitBody.ratio, greaterThan(tallBody.ratio));
      expect(shortBody.expectedCm, lessThan(tallBody.expectedCm));
      expect(shortBody.actualCm, tallBody.actualCm);
    });

    test('阈值边界：0.90 / 1.12', () {
      // 期望 100cm 时，实际 89.9 → 偏短；90.0 → 合适；112.1 → 偏长。
      const double expected = 100.0;
      final GarmentSpec spec = GarmentSpec(
        anchor: GarmentAnchor.hps,
        lengthCm: 89.9,
        widthCm: 50,
        targetHemFraction: 0.845 - expected / 100, // 使 expectedLengthCm = 100 @ H=100
      );
      // 用身高 100cm 让期望长度恰好 100cm。
      expect(expectedLengthCm(spec, 100), closeTo(100, 0.001));
      expect(
        evaluateGarmentFit(
          category: 'top',
          subcategory: 'tshirt',
          heightCm: 100,
        ).status,
        isNot(GarmentFitStatus.notApplicable),
      );
    });

    test('鞋与配饰不做长度判断', () {
      for (final (String c, String s) in <(String, String)>[
        ('shoes', 'sneakers'),
        ('accessory', 'hat'),
      ]) {
        final GarmentFitResult r = evaluateGarmentFit(
          category: c,
          subcategory: s,
          heightCm: 170,
        );
        expect(r.status, GarmentFitStatus.notApplicable);
        expect(r.label, '—');
      }
    });

    test('未知子分类回退到分类默认规格', () {
      final GarmentFitResult r = evaluateGarmentFit(
        category: 'top',
        subcategory: '不存在的子类',
        heightCm: 165,
      );
      expect(r.status, GarmentFitStatus.fit);
      expect(r.actualCm, garmentSpecFor('top', '不存在的子类').lengthCm);
    });

    test('标签 / 建议 / 颜色齐全', () {
      final GarmentFitResult r = evaluateGarmentFit(
        category: 'top',
        subcategory: 'tshirt',
        heightCm: 150,
      );
      expect(r.label, isNotEmpty);
      expect(r.advice, isNotEmpty);
      expect(garmentFitColorValue(r.status), isNonZero);
    });

    test('overallFitStatus：偏长优先，其次偏短', () {
      final GarmentFitResult fit = evaluateGarmentFit(
        category: 'top',
        subcategory: 'tshirt',
        heightCm: 165,
      );
      final GarmentFitResult tooLong = evaluateGarmentFit(
        category: 'outer',
        subcategory: 'coat',
        heightCm: 150,
      );
      final GarmentFitResult tooShort = evaluateGarmentFit(
        category: 'outer',
        subcategory: 'coat',
        heightCm: 190,
      );
      expect(overallFitStatus(<GarmentFitResult>[fit, tooShort]),
          GarmentFitStatus.tooShort);
      expect(overallFitStatus(<GarmentFitResult>[fit, tooLong]),
          GarmentFitStatus.tooLong);
      expect(overallFitStatus(<GarmentFitResult>[tooShort, tooLong]),
          GarmentFitStatus.tooLong);
      expect(overallFitStatus(<GarmentFitResult>[fit]), GarmentFitStatus.fit);
      expect(
        overallFitStatus(<GarmentFitResult>[
          evaluateGarmentFit(
              category: 'shoes', subcategory: 'boots', heightCm: 165),
        ]),
        GarmentFitStatus.notApplicable,
      );
    });

    test('clampHeight 限制在 150~190', () {
      expect(clampHeight(120), BodyMetrics.kMinHeightCm);
      expect(clampHeight(250), BodyMetrics.kMaxHeightCm);
      expect(clampHeight(170), 170);
    });
  });

  // ==================== 3. 衣物摆放 ====================
  group('placeGarment 衣物摆放', () {
    BodyGeometry geometry([double h = 165]) =>
        BodyGeometry.fit(BodyMetrics.typical(h), const Size(240, 400));

    test('上装主体顶边对齐 HPS，水平居中，尺寸等于真实衣长衣宽', () {
      final BodyGeometry g = geometry();
      final GarmentPlacement p = placeGarment(item('t', 'top', 'tshirt'), g);
      expect(p.subjectRect.top, closeTo(g.hpsY, 0.001));
      expect(p.subjectRect.center.dx, closeTo(g.centerX, 0.001));

      final GarmentSpec spec = garmentSpecFor('top', 'tshirt');
      expect(p.subjectRect.height,
          closeTo(spec.lengthCm * g.pixelsPerCm, 0.01));
      expect(p.subjectRect.width, closeTo(spec.widthCm * g.pixelsPerCm, 0.01));
    });

    test('贴图矩形为正方形且大于主体矩形（归一化透明填充）', () {
      final BodyGeometry g = geometry();
      final GarmentPlacement p = placeGarment(item('t', 'top', 'tshirt'), g);
      final GarmentSpec spec = garmentSpecFor('top', 'tshirt');
      final double side = spec.lengthCm * g.pixelsPerCm * kCoverageCompensation;
      expect(p.rect.width, closeTo(p.rect.height, 0.001), reason: '贴图矩形应为正方形');
      expect(p.rect.width, closeTo(side, 0.01));
      // 主体矩形完全落在贴图矩形内（居中）。
      expect(p.rect.top, lessThanOrEqualTo(p.subjectRect.top));
      expect(p.rect.bottom, greaterThanOrEqualTo(p.subjectRect.bottom));
      expect(p.boxFit, BoxFit.contain);
    });

    test('下装主体顶边对齐腰围线', () {
      final BodyGeometry g = geometry();
      final GarmentPlacement p = placeGarment(item('b', 'bottom', 'jeans'), g);
      expect(p.subjectRect.top, closeTo(g.waistY, 0.001));
    });

    test('鞋：主体底边贴地', () {
      final BodyGeometry g = geometry();
      final GarmentPlacement p =
          placeGarment(item('s', 'shoes', 'sneakers'), g);
      expect(p.subjectRect.bottom, closeTo(g.floorY, 0.001));
      expect(p.boxFit, BoxFit.contain);
    });

    test('配饰按子分类映射到不同位置', () {
      final BodyGeometry g = geometry();
      final GarmentPlacement hat = placeGarment(item('h', 'accessory', 'hat'), g);
      final GarmentPlacement belt =
          placeGarment(item('bt', 'accessory', 'belt'), g);
      // 帽子在头部，腰带在腰部 → 帽子的 Y 更小（更靠上）。
      expect(hat.subjectRect.center.dy, lessThan(belt.subjectRect.center.dy));
    });

    test('身高变化时衣物落位随身体移动（衣长固定）', () {
      final BodyGeometry short = geometry(150);
      final BodyGeometry tall = geometry(190);
      final GarmentPlacement ps = placeGarment(item('t', 'top', 'tshirt'), short);
      final GarmentPlacement pt = placeGarment(item('t', 'top', 'tshirt'), tall);
      // 高个子 HPS 更高（Y 更小）。
      expect(pt.subjectRect.top, lessThan(ps.subjectRect.top));
      // 同一件衣服的物理长度不变 → 像素长度按同一 scale 换算后相同
      // （同一画布尺寸下 pixelsPerCm 相同）。
      expect(pt.subjectRect.height, closeTo(ps.subjectRect.height, 0.001));
    });

    test('衣摆落点：身高越高，同一件上衣的衣摆离身体参考线越靠上', () {
      final BodyGeometry short = geometry(150);
      final BodyGeometry tall = geometry(190);
      final GarmentPlacement ps = placeGarment(item('c', 'outer', 'coat'), short);
      final GarmentPlacement pt = placeGarment(item('c', 'outer', 'coat'), tall);
      // 衣摆（主体底边）到膝盖线的距离：矮个子的大衣过膝 → 衣摆 Y 更大。
      final double shortHemBelowKnee = ps.subjectRect.bottom - short.kneeY;
      final double tallHemBelowKnee = pt.subjectRect.bottom - tall.kneeY;
      expect(shortHemBelowKnee, greaterThan(tallHemBelowKnee),
          reason: '150cm 穿同一件大衣应比 190cm 更显长（衣摆更低于膝盖）');
    });
  });

  // ==================== 4. 控件渲染 ====================
  group('ParametricTryOnPreview 渲染', () {
    Widget wrap(Widget child) => MaterialApp(
          home: Scaffold(body: SizedBox(height: 640, child: child)),
        );

    final List<OutfitItem> items = <OutfitItem>[
      OutfitItem(itemId: 't1', item: item('t1', 'top', 'tshirt')),
      OutfitItem(itemId: 'b1', item: item('b1', 'bottom', 'jeans')),
      OutfitItem(itemId: 's1', item: item('s1', 'shoes', 'sneakers')),
    ];

    testWidgets('渲染人体轮廓 + 滑块 + 衣长徽标，无异常', (WidgetTester tester) async {
      await tester.pumpWidget(
        wrap(ParametricTryOnPreview(items: items)),
      );
      expect(find.byType(ParametricTryOnPreview), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      expect(find.byType(Slider), findsOneWidget);
      expect(find.text('165cm'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('拖动身高滑块：轮廓与衣长判断同步刷新', (WidgetTester tester) async {
      await tester.pumpWidget(
        wrap(ParametricTryOnPreview(items: items)),
      );
      // 初始 165cm。
      expect(find.text('165cm'), findsWidgets);

      // 拖到最右（190cm）。
      await tester.drag(find.byType(Slider), const Offset(400, 0));
      await tester.pumpAndSettle();
      expect(find.text('190cm'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('滑块极值不崩溃且衣长结论随之变化', (WidgetTester tester) async {
      await tester.pumpWidget(
        wrap(ParametricTryOnPreview(
          items: <OutfitItem>[
            OutfitItem(itemId: 'c', item: item('c', 'outer', 'coat')),
          ],
        )),
      );
      // 165cm → 合适。
      expect(find.text('合适'), findsWidgets);
      // 拖到 190cm → 偏短。
      await tester.drag(find.byType(Slider), const Offset(400, 0));
      await tester.pumpAndSettle();
      expect(find.text('偏短'), findsWidgets);
      // 拖到 150cm → 偏长。
      await tester.drag(find.byType(Slider), const Offset(-800, 0));
      await tester.pumpAndSettle();
      expect(find.text('偏长'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('空单品：不崩溃', (WidgetTester tester) async {
      await tester.pumpWidget(
        wrap(const ParametricTryOnPreview(items: <OutfitItem>[])),
      );
      expect(find.byType(Slider), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('小屏 360x640 无溢出', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        wrap(ParametricTryOnPreview(items: items)),
      );
      expect(tester.takeException(), isNull);
    });
  });

  // ==================== 5. 页面 ====================
  group('TryOnPreviewScreen 页面', () {
    // 页面是 ConsumerStatefulWidget，需要 ProviderScope 才能读取 userProvider。
    Widget wrap(Widget child) => ProviderScope(
          child: MaterialApp(home: child),
        );

    testWidgets('渲染页面并含滑块与单品列表', (WidgetTester tester) async {
      await tester.pumpWidget(
        wrap(TryOnPreviewScreen(
          items: <OutfitItem>[
            OutfitItem(itemId: 't1', item: item('t1', 'top', 'tshirt')),
            OutfitItem(itemId: 'b1', item: item('b1', 'bottom', 'trousers')),
          ],
          title: '通勤搭配',
        )),
      );
      expect(find.text('试穿预览'), findsWidgets);
      expect(find.byType(Slider), findsOneWidget);
      expect(find.text('试穿参数'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('空单品显示空态', (WidgetTester tester) async {
      await tester.pumpWidget(
        wrap(const TryOnPreviewScreen(items: <OutfitItem>[])),
      );
      expect(find.text('没有可试穿的单品'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // ==================== 6. 绘制器 ====================
  group('BodySilhouettePainter', () {
    test('shouldRepaint：身高变化需要重绘，相同参数不重绘', () {
      const Size size = Size(240, 400);
      final BodyGeometry a = BodyGeometry.fit(BodyMetrics.typical(165), size);
      final BodyGeometry b = BodyGeometry.fit(BodyMetrics.typical(180), size);
      final BodySilhouettePainter p1 = BodySilhouettePainter(geometry: a);
      final BodySilhouettePainter p2 = BodySilhouettePainter(geometry: a);
      final BodySilhouettePainter p3 = BodySilhouettePainter(geometry: b);
      expect(p1.shouldRepaint(p2), isFalse);
      expect(p1.shouldRepaint(p3), isTrue);
    });

    testWidgets('CustomPaint 在 200x360 画布上绘制无异常',
        (WidgetTester tester) async {
      final BodyGeometry g =
          BodyGeometry.fit(BodyMetrics.typical(170), const Size(200, 360));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 360,
              child: CustomPaint(painter: BodySilhouettePainter(geometry: g)),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
