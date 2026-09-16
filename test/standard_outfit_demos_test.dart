import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/widgets/standard_outfit_demos.dart';

/// StandardOutfitDemos 组件：衣橱空态展示 3 张示例搭配。
void main() {
  testWidgets('空态示例搭配：渲染 3 张 Image + 标题，无溢出', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 360, height: 300, child: StandardOutfitDemos()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // 3 张示例卡片（每张包含一个 Image）。
    expect(find.byType(Image), findsNWidgets(3));
    // 点击第一张 → 弹 dialog（Dialog widget 出现）。
    await tester.tap(find.byType(Image).first);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
  });
}
