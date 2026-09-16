import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/presentation/outfit_preview.dart';

void main() {
  group('ClothingPlacement', () {
    test('copyWith 仅覆盖传入字段', () {
      const ClothingPlacement p = ClothingPlacement(
        imagePath: 'a',
        leftPercent: 0.1,
        topPercent: 0.2,
        widthPercent: 0.3,
        rotation: 10,
        z: 1,
        label: 'x',
      );
      final ClothingPlacement c = p.copyWith(leftPercent: 0.9, rotation: 45);
      expect(c.leftPercent, 0.9);
      expect(c.rotation, 45);
      // 未传入的字段保持不变。
      expect(c.topPercent, 0.2);
      expect(c.widthPercent, 0.3);
      expect(c.label, 'x');
    });
  });

  group('OutfitPlacementNotifier', () {
    late ProviderContainer container;
    setUp(() => container = ProviderContainer());
    tearDown(() => container.dispose());

    test('默认含 3 件演示数据（上衣/下装/配饰）', () {
      final List<ClothingPlacement> list =
          container.read(outfitPlacementsProvider);
      expect(list.length, 3);
      expect(
        list.map((ClothingPlacement p) => p.label),
        containsAll(<String>['上衣', '下装', '配饰']),
      );
    });

    test('update 整体替换列表', () {
      container
          .read(outfitPlacementsProvider.notifier)
          .update(const <ClothingPlacement>[
            ClothingPlacement(
              imagePath: 'x',
              leftPercent: 0,
              topPercent: 0,
              widthPercent: 1,
            ),
          ]);
      expect(container.read(outfitPlacementsProvider).length, 1);
    });

    test('add / removeAt / swap / clear', () {
      final OutfitPlacementNotifier n =
          container.read(outfitPlacementsProvider.notifier);
      n.add(const ClothingPlacement(
        imagePath: 'y',
        leftPercent: 0,
        topPercent: 0,
        widthPercent: 1,
        label: '新',
      ));
      expect(container.read(outfitPlacementsProvider).length, 4);

      n.removeAt(0);
      expect(container.read(outfitPlacementsProvider).length, 3);

      final List<ClothingPlacement> before =
          container.read(outfitPlacementsProvider);
      n.swap(0, 1);
      final List<ClothingPlacement> after =
          container.read(outfitPlacementsProvider);
      expect(after[0].label, before[1].label);
      expect(after[1].label, before[0].label);

      n.clear();
      expect(container.read(outfitPlacementsProvider), isEmpty);
    });
  });

  group('OutfitPreviewCanvas', () {
    testWidgets('按百分比渲染 3 件服装并正确换算像素', (WidgetTester tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 300,
                height: 400,
                child: OutfitPreviewCanvas(
                  placements: <ClothingPlacement>[
                    ClothingPlacement(
                      imagePath: 'assets/standard_library/item_top.png',
                      leftPercent: 0.25,
                      topPercent: 0.04,
                      widthPercent: 0.5,
                      label: '上衣',
                    ),
                    ClothingPlacement(
                      imagePath: 'assets/standard_library/item_bottom.png',
                      leftPercent: 0.25,
                      topPercent: 0.46,
                      widthPercent: 0.5,
                      label: '下装',
                    ),
                    ClothingPlacement(
                      imagePath: 'assets/standard_library/item_accessory.png',
                      leftPercent: 0.06,
                      topPercent: 0.05,
                      widthPercent: 0.22,
                      label: '配饰',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 3 个品类均渲染。
      expect(find.bySemanticsLabel('上衣'), findsOneWidget);
      expect(find.bySemanticsLabel('下装'), findsOneWidget);
      expect(find.bySemanticsLabel('配饰'), findsOneWidget);

      // 百分比→像素：上衣宽 = 0.5 × 300 = 150。
      final Image topImg = tester.widget<Image>(
        find.descendant(
          of: find.bySemanticsLabel('上衣'),
          matching: find.byType(Image),
        ),
      );
      expect(topImg.width, 150);

      // 每件服装都经过 Transform.rotate（旋转路径被覆盖）。
      expect(find.byType(Transform), findsAtLeastNWidgets(3));
    });

    testWidgets('rotation 转为对应旋转矩阵（90°）', (WidgetTester tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 200,
                height: 200,
                child: OutfitPreviewCanvas(
                  placements: <ClothingPlacement>[
                    ClothingPlacement(
                      imagePath: 'assets/standard_library/item_top.png',
                      leftPercent: 0,
                      topPercent: 0,
                      widthPercent: 0.5,
                      rotation: 90,
                      label: '上衣',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Transform transform = tester.widget<Transform>(
        find.ancestor(
          of: find.bySemanticsLabel('上衣'),
          matching: find.byType(Transform),
        ),
      );
      // 90° 旋转的存储矩阵：[cos, sin, ...] = [0, 1, ...]
      final List<double> s = transform.transform.storage;
      expect(s[0].abs(), lessThan(1e-6)); // cos(90°) ≈ 0
      expect((s[1] - 1).abs(), lessThan(1e-6)); // sin(90°) ≈ 1
    });
  });
}
