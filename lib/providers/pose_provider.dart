import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/pose_auto_switcher.dart';
import '../services/pose_preference_learner.dart';

/// 全局 POSE 自动切换控制器。
///
/// **为什么放在 provider 而不是页面私有状态**：预览页与语音层需要驱动**同一个**
/// 切换器 —— 用户在试穿页说「换个姿势」时，语音处理层（`voice_home_screen`）
/// 必须能操作当前正在展示的实例，否则会出现「语音改了另一个对象」的幽灵状态。
final Provider<PoseAutoSwitcher> poseSwitcherProvider =
    Provider<PoseAutoSwitcher>((Ref ref) {
  final PoseAutoSwitcher switcher = PoseAutoSwitcher(seed: DateTime.now().microsecond);
  ref.onDispose(switcher.stopAuto);
  return switcher;
});

/// POSE 偏好学习器（仅本地存储）。
final Provider<PosePreferenceLearner> posePreferenceLearnerProvider =
    Provider<PosePreferenceLearner>((Ref ref) => PosePreferenceLearner());

/// 用户 POSE 偏好权重（`poseId → 0~1`）。
///
/// 异步读取本地存储；读取失败时返回**空表**（评分会自动走中性值，
/// 不会因为读不到偏好就崩掉或让某个 POSE 恒胜）。
final FutureProvider<Map<String, double>> posePreferenceProvider =
    FutureProvider<Map<String, double>>((Ref ref) async {
  try {
    return await ref.read(posePreferenceLearnerProvider).weights();
  } catch (_) {
    return const <String, double>{};
  }
});
