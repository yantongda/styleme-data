/// 全端共享陈列控制器的 Riverpod 装配。
///
/// 启动时按平台能力探测、载入真实衣橱小数字与本地对话记录；
/// 任何端均以同一套 controller 驱动 ContourStage，不出现产品分叉。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/unified/controller.dart';
import '../core/unified/backends.dart';
import '../core/unified/inference.dart';
import '../core/unified/platform.dart';
import '../core/unified/slot.dart';

final unifiedPlatformProvider = Provider<UnifiedPlatformPort>((ref) => unifiedPlatform);

final unifiedControllerProvider = Provider<UnifiedOutfitController>((ref) {
  final port = ref.watch(unifiedPlatformProvider);
  final controller = UnifiedOutfitController(storage: port.createStorage());
  ref.onDispose(controller.dispose);
  return controller;
});

/// 当前设备按能力选出的推理档位（T0..T3）。
final unifiedTierProvider = FutureProvider<InferenceTier>((ref) async {
  final caps = await ref.watch(unifiedPlatformProvider).detectCapabilities();
  return caps.selectTier();
});

/// 按标签分组的衣橱件数（风格 / 品类 / 色系），供图鉴页显示。
final unifiedTagCountsProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  await ref.watch(unifiedBootstrapProvider.future);
  return ref.watch(unifiedPlatformProvider).tagCounts();
});

/// 平台能力探测 + 真实衣橱目录/状态装载。
final unifiedBootstrapProvider = FutureProvider<void>((ref) async {
  final controller = ref.watch(unifiedControllerProvider);
  final port = ref.watch(unifiedPlatformProvider);
  final tier = await ref.watch(unifiedTierProvider.future);
  controller.setBackend(await createBackendForTier(tier));
  final counts = await port.createCountSource().countsBySlot();
  controller.updateCatalog(mergeWardrobeCounts(defaultDemoCatalog(), counts));
  final storage = port.createStorage();
  final state = await storage.loadState();
  final turns = await storage.loadTurns();
  final wornLog = await storage.loadWornLog();
  if (state != null || turns.isNotEmpty || wornLog.isNotEmpty) {
    controller.restore(state: state, turns: turns, wornLog: wornLog);
  }
});
