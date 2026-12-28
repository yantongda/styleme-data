// 全端共享契约与响应式陈列骨架测试。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/unified/controller.dart';
import 'package:styleme/core/unified/inference.dart';
import 'package:styleme/core/unified/slot.dart';
import 'package:styleme/widgets/unified/contour_stage.dart';

void main() {
  test('端侧聊天只改一两格，其余不动，且小数字语义为衣橱件数', () async {
    final controller = UnifiedOutfitController();
    final before = controller.state;
    final reply = await controller.send('今天接孩子，想舒服点');

    expect(reply.text, isNotEmpty);
    expect(reply.patch.slot, OutfitSlot.shoes);
    expect(controller.state.indexOf(OutfitSlot.shoes), 1);
    expect(controller.state.indexOf(OutfitSlot.hat), before.indexOf(OutfitSlot.hat));
    expect(controller.state.indexOf(OutfitSlot.jewel), before.indexOf(OutfitSlot.jewel));
    expect(controller.state.indexOf(OutfitSlot.top), before.indexOf(OutfitSlot.top));
    expect(controller.optionOf(OutfitSlot.shoes).countInWardrobe, 1);
    expect(controller.turns.last.role, 'ai');
  });

  test('「不是这个」撤回上一处，恢复刚才的样子', () async {
    final controller = UnifiedOutfitController();
    await controller.send('想舒服点');
    expect(controller.state.indexOf(OutfitSlot.shoes), 1);
    await controller.send('不是这个');
    expect(controller.state.indexOf(OutfitSlot.shoes), 0);
    expect(controller.turns.last.text, contains('撤回'));
  });

  test('点单品只换该格，换一套渐进只动三格', () {
    final controller = UnifiedOutfitController();
    controller.selectOption(OutfitSlot.jewel, 2);
    expect(controller.state.indexOf(OutfitSlot.jewel), 2);
    expect(controller.state.indexOf(OutfitSlot.top), 0);
    expect(controller.countOf(OutfitSlot.jewel), 3);

    controller.swapSet();
    expect(controller.changed, containsAll([
      OutfitSlot.top,
      OutfitSlot.jewel,
      OutfitSlot.shoes,
    ]));
    expect(controller.changed.contains(OutfitSlot.hat), isFalse);
  });

  test('能力探测按端升降级，且后端共用同一产品契约', () async {
    expect(
      const DeviceCapabilities(ramGb: 6, web: false, localLlmReady: true).selectTier(),
      InferenceTier.onDeviceLlm,
    );
    expect(
      const DeviceCapabilities(ramGb: 3.5, web: true, localLlmReady: true).selectTier(),
      InferenceTier.onDeviceLite,
    );
    expect(
      const DeviceCapabilities(ramGb: 2, web: false, cloudAssistAllowed: true).selectTier(),
      InferenceTier.cloudAssist,
    );
    expect(
      const DeviceCapabilities(ramGb: 2, web: false).selectTier(),
      InferenceTier.safeFallback,
    );

    // 不同档位对同一句话产出同一类型的 OutfitPatch，UI 无需分叉。
    for (final tier in InferenceTier.values) {
      final backend = MockInferenceBackend(tier: tier);
      final reply = await backend.chat(
        '想舒服点',
        ChatContext(state: OutfitState.initial(), catalog: defaultDemoCatalog()),
      );
      expect(reply.patch.slot, OutfitSlot.shoes);
      expect(reply.patch.optionIndex, 1);
    }
  });

  testWidgets('手机竖屏与桌面宽屏共用同一 Widget 树且无溢出', (tester) async {
    final controller = UnifiedOutfitController();
    for (final size in [
      const Size(360, 780),
      const Size(1280, 800),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ContourStage(controller: controller, compact: size.width < 600),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('今天穿这套'), findsOneWidget);
      expect(find.text('换一套'), findsOneWidget);
      expect(find.text('就穿这套'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('点开卡片候选并只替换一格', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final controller = UnifiedOutfitController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ContourStage(controller: controller)),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel(RegExp(r'帽子 米色遮阳帽')));
    await tester.pumpAndSettle();
    expect(find.text('按当前流行挑的 · 只换这一格'), findsOneWidget);

    await tester.tap(find.text('深蓝渔夫帽'));
    await tester.pumpAndSettle();
    expect(controller.state.indexOf(OutfitSlot.hat), 2);
    expect(controller.state.indexOf(OutfitSlot.top), 0);
    expect(controller.countOf(OutfitSlot.hat), 0);
  });
}
