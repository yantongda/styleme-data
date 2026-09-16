import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:styleme/core/responsive.dart';
import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/screens/settings_screen.dart';
import 'package:styleme/widgets/outfit_preview_card.dart';

/// 覆盖常见小屏比例：16:9（360x640）、19.5:9（360x780）、20:9（392x850）、
/// 21:9（412x915），验证关键响应式页面无布局溢出。
final List<Size> _smallScreens = <Size>[
  const Size(360, 640), // 16:9
  const Size(360, 780), // 19.5:9
  const Size(392, 850), // 20:9
  const Size(412, 915), // 21:9
];

void main() {
  setUp(() {
    // SharedPreferences 内存 mock（设置页语音/隐私开关读取）。
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  for (final Size size in _smallScreens) {
    testWidgets(
      '设置页在 ${size.width}x${size.height} 无溢出',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: size),
            child: const ProviderScope(
              child: MaterialApp(home: SettingsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // 溢出在测试框架中会被记录为异常；此处断言无异常即无溢出。
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('组合预览平铺/2D 在小屏无溢出', (WidgetTester tester) async {
    final List<OutfitItem> items = <OutfitItem>[
      OutfitItem(
        itemId: '1',
        item: WardrobeItem.create(
          name: '白T',
          category: 'top',
          subcategory: 'tshirt',
          color: '白色',
        ),
      ),
      OutfitItem(
        itemId: '2',
        item: WardrobeItem.create(
          name: '牛仔裤',
          category: 'bottom',
          subcategory: 'jeans',
          color: '蓝色',
        ),
      ),
      OutfitItem(
        itemId: '3',
        item: WardrobeItem.create(
          name: '运动鞋',
          category: 'shoes',
          subcategory: 'sneakers',
          color: '白色',
        ),
      ),
    ];

    for (final PreviewStrategy strategy in <PreviewStrategy>[
      PreviewStrategy.tiled,
      PreviewStrategy.composite2d,
    ]) {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(360, 780)),
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 240,
                  height: 200,
                  child: OutfitPreviewCard(
                    items: items,
                    strategy: strategy,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: 'strategy=$strategy 不应溢出');
    }
  });
}
