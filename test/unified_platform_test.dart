// 全端平台抽象与真实衣橱小数字合并测试。
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/unified/controller.dart';
import 'package:styleme/core/unified/backends.dart';
import 'package:styleme/core/unified/inference.dart';
import 'package:styleme/core/unified/platform.dart';
import 'package:styleme/core/unified/platform_io.dart';
import 'package:styleme/core/unified/slot.dart';

void main() {
  test('能力探测在手机/桌面/Web 上选档，且均可降级', () {
    expect(
      const DeviceCapabilities(ramGb: 4, web: false, localLlmReady: true).selectTier(),
      InferenceTier.onDeviceLlm,
    );
    expect(
      const DeviceCapabilities(ramGb: 2, web: true, localLlmReady: true).selectTier(),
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
  });

  test('条件导入给出当前平台端口，接口一致', () async {
    final port = unifiedPlatform;
    final caps = await port.detectCapabilities();
    expect(caps.ramGb, greaterThan(0));
    expect(port.createStorage(), isA<UnifiedStorage>());
    expect(port.createCountSource(), isA<WardrobeCountSource>());
  });

  test('真实衣橱分类码映射到共享部位', () {
    expect(SqliteWardrobeCountSource.slotOf('top', '', ''), OutfitSlot.top);
    expect(SqliteWardrobeCountSource.slotOf('outer', '', ''), OutfitSlot.outer);
    expect(SqliteWardrobeCountSource.slotOf('bottom', '', ''), OutfitSlot.bottom);
    expect(SqliteWardrobeCountSource.slotOf('shoes', '', ''), OutfitSlot.shoes);
    expect(SqliteWardrobeCountSource.slotOf('accessory', '帽子', ''), OutfitSlot.hat);
    expect(SqliteWardrobeCountSource.slotOf('accessory', '托特包', ''), OutfitSlot.bag);
    expect(SqliteWardrobeCountSource.slotOf('accessory', '项链', ''), OutfitSlot.jewel);
    expect(SqliteWardrobeCountSource.slotOf('unknown', '', ''), isNull);
  });

  test('真实衣橱件数覆盖小数字，零录入时保留演示值', () {
    final merged = mergeWardrobeCounts(
      defaultDemoCatalog(),
      {OutfitSlot.top: 7, OutfitSlot.shoes: 0},
    );
    expect(merged[OutfitSlot.top]!.options.first.countInWardrobe, 7);
    expect(merged[OutfitSlot.shoes]!.options.first.countInWardrobe, 2);
    expect(merged[OutfitSlot.hat]!.options.first.countInWardrobe, 2);
  });

  test('内存存储可恢复陈列与对话', () async {
    final storage = InMemoryUnifiedStorage();
    final controller = UnifiedOutfitController(storage: storage);
    controller.selectOption(OutfitSlot.jewel, 2);
    await controller.send('想舒服点');
    await controller.flushPersistence();
    final restored = UnifiedOutfitController(storage: storage);
    restored.restore(
      state: await storage.loadState(),
      turns: await storage.loadTurns(),
    );
    expect(restored.state.indexOf(OutfitSlot.jewel), 2);
    expect(restored.state.indexOf(OutfitSlot.shoes), 1);
    expect(restored.turns.length, greaterThanOrEqualTo(3));
  });

  test('后端工厂按档位产出同契约后端，超时自动降级安全网', () async {
    for (final tier in InferenceTier.values) {
      final backend = await createBackendForTier(tier);
      expect(backend.tier, tier);
      final reply = await backend.chat(
        '换双鞋',
        ChatContext(state: OutfitState.initial(), catalog: defaultDemoCatalog()),
      );
      expect(reply.text, isNotEmpty);
      expect(reply.patch.slot, OutfitSlot.shoes);
    }
    final resilient = ResilientBackend(
      primary: const _SlowBackend(),
      timeout: const Duration(milliseconds: 20),
    );
    final reply = await resilient.chat(
      '想舒服点',
      ChatContext(state: OutfitState.initial(), catalog: defaultDemoCatalog()),
    );
    expect(reply.patch.slot, OutfitSlot.shoes);
  });
}

class _SlowBackend extends InferenceBackend {
  const _SlowBackend() : super(tier: InferenceTier.onDeviceLlm);

  @override
  Future<ChatReply> chat(String text, ChatContext context) =>
      Future<ChatReply>.delayed(
        const Duration(seconds: 2),
        () => const ChatReply(text: 'late'),
      );
}
