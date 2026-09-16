import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/widgets/outfit_preview_card.dart';

/// OutfitPreviewCard 渲染冒烟测试（宿主环境，无真实图片文件时走占位）。
void main() {
  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(body: Center(child: child)),
      );

  testWidgets('空单品列表：渲染空态占位，不崩溃', (WidgetTester tester) async {
    await tester.pumpWidget(
      wrap(const OutfitPreviewCard(items: <OutfitItem>[], height: 200)),
    );
    expect(find.byType(OutfitPreviewCard), findsOneWidget);
    expect(find.byIcon(Icons.checkroom_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('含 5 类单品（无图片）：各分类占位正确，不崩溃', (WidgetTester tester) async {
    WardrobeItem make(String category, String sub) => WardrobeItem.create(
          name: sub,
          category: category,
          subcategory: sub,
        );
    final List<OutfitItem> items = <OutfitItem>[
      OutfitItem(itemId: 't1', item: make('top', 'tshirt')),
      OutfitItem(itemId: 'b1', item: make('bottom', 'trousers')),
      OutfitItem(itemId: 'o1', item: make('outer', 'jacket')),
      OutfitItem(itemId: 's1', item: make('shoes', 'sneakers')),
      OutfitItem(itemId: 'a1', item: make('accessory', 'hat')),
    ];

    await tester.pumpWidget(
      wrap(OutfitPreviewCard(items: items, height: 200)),
    );
    expect(find.byType(OutfitPreviewCard), findsOneWidget);
    // 5 个单品各渲染一个贴片占位。
    expect(find.byIcon(Icons.checkroom_outlined), findsNWidgets(5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('显示保存按钮（截图保存需真机验证，宿主仅验证按钮渲染）',
      (WidgetTester tester) async {
    final List<OutfitItem> items = <OutfitItem>[
      OutfitItem(
        itemId: 't1',
        item: WardrobeItem.create(
            name: 'T恤', category: 'top', subcategory: 'tshirt'),
      ),
    ];
    await tester.pumpWidget(
      wrap(OutfitPreviewCard(items: items, height: 200, showSaveButton: true)),
    );
    expect(find.byIcon(Icons.download_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('showModelTemplate=true 叠加预置模特模板背景，无崩溃',
      (WidgetTester tester) async {
    final List<OutfitItem> items = <OutfitItem>[
      OutfitItem(
        itemId: 't1',
        item: WardrobeItem.create(
            name: 'T恤', category: 'top', subcategory: 'tshirt'),
      ),
      OutfitItem(
        itemId: 'b1',
        item: WardrobeItem.create(
            name: '裤', category: 'bottom', subcategory: 'jeans'),
      ),
    ];
    await tester.pumpWidget(
      wrap(OutfitPreviewCard(
        items: items,
        height: 200,
        showModelTemplate: true,
        showSaveButton: true,
      )),
    );
    await tester.pumpAndSettle();
    // 背景层加载（可能 errorBuilder 兜底），但不应抛异常。
    expect(tester.takeException(), isNull);
    // 合成 + 保存按钮 + 单品贴片均在。
    expect(find.byIcon(Icons.download_outlined), findsOneWidget);
  });
}
