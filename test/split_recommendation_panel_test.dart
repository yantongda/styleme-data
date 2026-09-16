import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/responsive.dart';
import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/widgets/split_recommendation_panel.dart';

Outfit fakeOutfit(int i) {
  return Outfit(
    id: 'o$i',
    reason: '理由$i：通勤休闲，舒适耐看',
    voiceText: '第 $i 套搭配',
    items: <OutfitItem>[
      OutfitItem(
        itemId: 'w$i',
        item: WardrobeItem.create(
          name: '单品$i',
          category: 'top',
          subcategory: 'tshirt',
          color: '白色',
        ),
      ),
    ],
  );
}

void main() {
  Future<void> pumpPanel(
    WidgetTester tester,
    List<Outfit> outfits, {
    Size size = const Size(1280, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 1000,
              height: 380,
              child: SplitRecommendationPanel(
                outfits: outfits,
                strategy: PreviewStrategy.composite2d,
                onSatisfied: () {},
                onRefresh: () {},
                onShowDetail: (_) {},
                onShowItem: (_, __) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('大屏分栏渲染无溢出：左效果图 + 右列表', (WidgetTester tester) async {
    await pumpPanel(tester, <Outfit>[fakeOutfit(1), fakeOutfit(2)]);
    expect(tester.takeException(), isNull);
    // 左栏展示选中套（理由1 出现在左栏 + 右栏列表 = 2 处）。
    expect(find.textContaining('理由1'), findsNWidgets(2));
    expect(find.textContaining('理由2'), findsOneWidget);
    // 操作按钮存在。
    expect(find.text('满意'), findsOneWidget);
    expect(find.text('换一套'), findsOneWidget);
  });

  testWidgets('点击右栏卡片切换左栏选中套', (WidgetTester tester) async {
    await pumpPanel(tester, <Outfit>[fakeOutfit(1), fakeOutfit(2)]);
    expect(find.textContaining('理由1'), findsNWidgets(2));

    await tester.tap(find.textContaining('理由2').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // 选中切换后：理由2 变为 2 处（左栏 + 列表），理由1 剩 1 处。
    expect(find.textContaining('理由2'), findsNWidgets(2));
    expect(find.textContaining('理由1'), findsOneWidget);
  });

  testWidgets('平板横屏 900x600 分栏仍可用且无溢出', (WidgetTester tester) async {
    await pumpPanel(
      tester,
      <Outfit>[fakeOutfit(1)],
      size: const Size(900, 600),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('为你搭配'), findsOneWidget);
  });

  testWidgets('空列表保护：不崩溃', (WidgetTester tester) async {
    await pumpPanel(tester, const <Outfit>[]);
    expect(tester.takeException(), isNull);
  });
}
