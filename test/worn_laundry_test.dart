// 节点 8：点头确认 → 记入今天穿过 → 累计到阈值提醒洗护 → 已洗好清零。
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/unified/controller.dart';
import 'package:styleme/core/unified/platform.dart';

void main() {
  test('确认一次记入穿着日志，同日同套不重复记', () {
    final controller = UnifiedOutfitController();
    expect(controller.wearCountToday, 0);
    controller.confirm();
    expect(controller.wornLog.length, 1);
    expect(controller.wearCountToday, 1);
    controller.confirm();
    expect(controller.wornLog.length, 1);
  });

  test('达到洗护阈值提示，已洗好后清零', () {
    final controller = UnifiedOutfitController();
    for (var i = 0; i < UnifiedOutfitController.laundryThreshold; i++) {
      controller.swapSet();
      controller.confirm();
    }
    expect(controller.laundryDue, isTrue);
    expect(controller.laundryHint, contains('该洗了'));
    controller.markLaundryDone();
    expect(controller.laundryDue, isFalse);
    expect(controller.wornLog, isEmpty);
  });

  test('日志经存储保存与恢复', () async {
    final storage = InMemoryUnifiedStorage();
    final controller = UnifiedOutfitController(storage: storage);
    controller.confirm();
    await controller.flushPersistence();
    final restored = UnifiedOutfitController(storage: storage);
    restored.restore(wornLog: await storage.loadWornLog());
    expect(restored.wornLog.length, 1);
  });
}
