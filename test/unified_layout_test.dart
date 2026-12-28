// 多尺寸布局回归：卡片、候选面板、明细页均不得溢出或越界。
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/unified/controller.dart';
import 'package:styleme/core/unified/slot.dart';
import 'package:styleme/widgets/unified/contour_stage.dart';

void main() {
  for (final size in [
    const Size(320, 568),
    const Size(360, 640),
    const Size(390, 844),
    const Size(1280, 800),
    const Size(1920, 1080),
  ]) {
    testWidgets('布局 ${size.width.toInt()}x${size.height.toInt()} 无溢出且卡片在陈列区内', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final controller = UnifiedOutfitController();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ContourStage(controller: controller)),
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final chatTop = tester.getRect(find.byType(TextField)).top;
      for (final slot in OutfitSlot.values) {
        final option = controller.optionOf(slot);
        final finder = find.bySemanticsLabel(RegExp('${slot.label} ${option.label}'));
        expect(finder, findsOneWidget, reason: '${slot.label} 卡片缺失');
        final rect = tester.getRect(finder);
        expect(rect.top, greaterThanOrEqualTo(0.0), reason: '${slot.label} 顶部越界');
        expect(rect.bottom, lessThanOrEqualTo(size.height), reason: '${slot.label} 底部越界');
        expect(rect.bottom, lessThanOrEqualTo(chatTop), reason: '${slot.label} 压到对话条');
        expect(rect.left, greaterThanOrEqualTo(0.0), reason: '${slot.label} 左侧越界');
        expect(rect.right, lessThanOrEqualTo(size.width), reason: '${slot.label} 右侧越界');
      }
    });
  }

  testWidgets('展开候选面板无溢出', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final controller = UnifiedOutfitController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ContourStage(controller: controller)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('帽子 米色遮阳帽')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('按当前流行挑的 · 只换这一格'), findsOneWidget);
  });

  for (final scale in [1.3, 1.5, 2.0]) {
    testWidgets('系统大字体 ${scale}x 下 360x640 无溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final controller = UnifiedOutfitController();
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(
          size: const Size(360, 640),
          textScaler: TextScaler.linear(scale),
        ),
        child: MaterialApp(
          home: Scaffold(body: ContourStage(controller: controller)),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.renderObject<RenderParagraph>(find.text('今天穿这套')).textScaler.scale(14),
        14 * scale,
        reason: '大字体缩放未生效',
      );
      expect(find.text('今天穿这套'), findsOneWidget);
      expect(find.text('换一套'), findsOneWidget);
      expect(find.text('就穿这套'), findsOneWidget);
      await tester.tap(find.text('就穿这套'));
      await tester.pumpAndSettle();
      expect(find.text('这一身明细'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
