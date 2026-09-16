import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/models/pose_template.dart';
import 'package:styleme/services/pose_auto_switcher.dart';
import 'package:styleme/services/pose_preference_learner.dart';

/// POSE 自动切换控制器 + 偏好学习测试。
///
/// 时间**完全由测试注入**（[PoseAutoSwitcher.advance]），因此不依赖真实等待，
/// 也不会有 flaky 的定时测试。
void main() {
  List<String> allIds() =>
      <String>[for (final PoseTemplate p in kPoseTemplates) p.id];

  PoseAutoSwitcher switcher({int? seed}) => PoseAutoSwitcher(seed: seed)
    ..setRanked(allIds());

  group('初始化与状态', () {
    test('setRanked 后立即展示首选 POSE 并处于自动轮播', () {
      final PoseAutoSwitcher s = switcher(seed: 1);
      expect(s.currentId, allIds().first);
      expect(s.autoPlaying, isTrue);
      expect(s.paused, isFalse);
      expect(s.stopped, isFalse);
      expect(s.elapsedOnCurrent, Duration.zero);
    });

    test('状态快照带中文展示名', () {
      final PoseAutoSwitcher s = switcher(seed: 1);
      expect(s.state.currentName, poseById(allIds().first).displayName);
    });

    test('空列表 → 回退为全部 POSE（不崩、不留空）', () {
      final PoseAutoSwitcher s = PoseAutoSwitcher(seed: 1)..setRanked(<String>[]);
      expect(s.currentId.isNotEmpty, isTrue);
    });

    test('仅 1 个候选 → 永不切换（不崩）', () {
      final PoseAutoSwitcher s = PoseAutoSwitcher(seed: 1)
        ..setRanked(<String>['front']);
      s.advance(const Duration(seconds: 60));
      expect(s.currentId, 'front');
    });
  });

  group('按停留时长自动切换', () {
    test('满 5 秒切到下一个，且不会立刻重复上一个', () {
      final PoseAutoSwitcher s = switcher(seed: 7);
      final String first = s.currentId;
      // 每秒推进，共 5 秒 → 触发一次切换。
      for (int i = 0; i < 5; i++) {
        s.advance(const Duration(seconds: 1));
      }
      expect(s.currentId, isNot(first));
      expect(s.elapsedOnCurrent, Duration.zero, reason: '切换后停留计时应重置');
    });

    test('未满 5 秒不切换', () {
      final PoseAutoSwitcher s = switcher(seed: 7);
      final String first = s.currentId;
      for (int i = 0; i < 4; i++) {
        s.advance(const Duration(seconds: 1));
      }
      expect(s.currentId, first);
      expect(s.elapsedOnCurrent, const Duration(seconds: 4));
    });

    test('连续轮播会遍历全部 POSE，且从不连续重复', () {
      final PoseAutoSwitcher s = switcher(seed: 11);
      final Set<String> seen = <String>{s.currentId};
      String prev = s.currentId;
      for (int cycle = 0; cycle < 12; cycle++) {
        s.advance(const Duration(seconds: 5));
        expect(s.currentId, isNot(prev), reason: '不应连续两次展示同一姿态');
        seen.add(s.currentId);
        prev = s.currentId;
      }
      expect(seen, allIds().toSet(), reason: '多轮之后应覆盖全部 POSE');
    });

    test('同一随机种子 → 切换序列可复现（测试友好）', () {
      final PoseAutoSwitcher a = switcher(seed: 42);
      final PoseAutoSwitcher b = switcher(seed: 42);
      final List<String> seqA = <String>[];
      final List<String> seqB = <String>[];
      for (int i = 0; i < 10; i++) {
        a.advance(const Duration(seconds: 5));
        b.advance(const Duration(seconds: 5));
        seqA.add(a.currentId);
        seqB.add(b.currentId);
      }
      expect(seqA, seqB);
    });

    test('不同种子 → 顺序不同（避免机械循环）', () {
      final PoseAutoSwitcher a = switcher(seed: 1);
      final PoseAutoSwitcher b = switcher(seed: 999);
      final List<String> seqA = <String>[];
      final List<String> seqB = <String>[];
      for (int i = 0; i < 6; i++) {
        a.advance(const Duration(seconds: 5));
        b.advance(const Duration(seconds: 5));
        seqA.add(a.currentId);
        seqB.add(b.currentId);
      }
      expect(seqA, isNot(seqB));
    });
  });

  group('用户交互暂停 / 恢复', () {
    test('交互期间完全冻结（不切换、不计停留）', () {
      final PoseAutoSwitcher s = switcher(seed: 3);
      final String before = s.currentId;
      s.beginInteraction();
      expect(s.paused, isTrue);
      expect(s.autoPlaying, isFalse);
      for (int i = 0; i < 30; i++) {
        s.advance(const Duration(seconds: 1));
      }
      expect(s.currentId, before);
      expect(s.elapsedOnCurrent, Duration.zero);
    });

    test('交互结束后 3 秒宽限期内仍不切换，之后恢复', () {
      final PoseAutoSwitcher s = switcher(seed: 3);
      final String before = s.currentId;
      s.beginInteraction();
      s.advance(const Duration(seconds: 10));
      s.endInteraction();
      expect(s.paused, isTrue, reason: '宽限期内仍视为暂停');

      s.advance(const Duration(seconds: 1));
      s.advance(const Duration(seconds: 1));
      expect(s.currentId, before, reason: '宽限期未过完不应切换');
      expect(s.paused, isTrue);

      // 宽限期用尽 + 满足停留时长 → 恢复自动切换。
      s.advance(const Duration(seconds: 1)); // 用尽宽限
      expect(s.paused, isFalse);
      s.advance(const Duration(seconds: 5));
      expect(s.currentId, isNot(before));
      expect(s.autoPlaying, isTrue);
    });

    test('大跨度 delta 也会结转剩余时间（不会整块吞掉）', () {
      final PoseAutoSwitcher s = switcher(seed: 5);
      final String before = s.currentId;
      s.beginInteraction();
      s.endInteraction();
      // 一次给 8 秒：3 秒宽限 + 5 秒停留 → 应恰好触发切换。
      s.advance(const Duration(seconds: 8));
      expect(s.currentId, isNot(before));
    });
  });

  group('停止与恢复', () {
    test('「别动了」后长时间不切换', () {
      final PoseAutoSwitcher s = switcher(seed: 9);
      final String before = s.currentId;
      s.stopAuto();
      expect(s.stopped, isTrue);
      expect(s.autoPlaying, isFalse);
      for (int i = 0; i < 60; i++) {
        s.advance(const Duration(seconds: 1));
      }
      expect(s.currentId, before);
    });

    test('「继续」后恢复自动切换', () {
      final PoseAutoSwitcher s = switcher(seed: 9);
      s.stopAuto();
      final String before = s.currentId;
      s.resumeNow();
      expect(s.stopped, isFalse);
      expect(s.autoPlaying, isTrue);
      s.advance(const Duration(seconds: 5));
      expect(s.currentId, isNot(before));
    });

    test('停止状态下语音「换个姿势」应生效（主动要求换就继续）', () {
      final PoseAutoSwitcher s = switcher(seed: 9);
      s.stopAuto();
      final String before = s.currentId;
      s.next();
      expect(s.currentId, isNot(before));
      expect(s.stopped, isFalse);
      expect(s.autoPlaying, isTrue);
    });
  });

  group('手动切换', () {
    test('next() 立即切换并重置计时', () {
      final PoseAutoSwitcher s = switcher(seed: 13);
      final String before = s.currentId;
      s.advance(const Duration(seconds: 3));
      s.next();
      expect(s.currentId, isNot(before));
      expect(s.elapsedOnCurrent, Duration.zero);
    });

    test('jumpTo 跳到指定 POSE', () {
      final PoseAutoSwitcher s = switcher(seed: 13);
      s.jumpTo('side');
      expect(s.currentId, 'side');
      // 下一轮不应立刻回到 side。
      s.advance(const Duration(seconds: 5));
      expect(s.currentId, isNot('side'));
    });

    test('jumpTo 非法 id 被忽略（不破坏当前状态）', () {
      final PoseAutoSwitcher s = switcher(seed: 13);
      final String before = s.currentId;
      s.jumpTo('');
      s.jumpTo('not_exist');
      expect(s.currentId, before);
    });
  });

  group('偏好学习（PosePreferenceLearner）', () {
    late InMemoryPosePreferenceStore store;
    late PosePreferenceLearner learner;

    setUp(() {
      store = InMemoryPosePreferenceStore();
      learner = PosePreferenceLearner(store: store);
    });

    test('停留时长累加', () async {
      await learner.recordDwell('front', const Duration(seconds: 3));
      await learner.recordDwell('front', const Duration(seconds: 2));
      expect(await learner.totalDwell('front'), const Duration(seconds: 5));
    });

    test('零 / 负时长忽略', () async {
      await learner.recordDwell('front', Duration.zero);
      await learner.recordDwell('front', const Duration(seconds: -3));
      expect(await learner.totalDwell('front'), Duration.zero);
    });

    test('异常长停留被截断（防切后台污染偏好）', () async {
      await learner.recordDwell('front', const Duration(hours: 2));
      expect(
        await learner.totalDwell('front'),
        PosePreferenceLearner.kMaxCountedDwell,
      );
    });

    test('主动切换次数累加', () async {
      await learner.recordManualSwitch('side');
      await learner.recordManualSwitch('side');
      expect(await learner.manualSwitchCount('side'), 2);
    });

    test('无数据时全部为中性权重', () async {
      final Map<String, double> w = await learner.weights();
      for (final PoseTemplate p in kPoseTemplates) {
        expect(w[p.id], closeTo(PosePreferenceLearner.kNeutralWeight, 1e-9));
      }
    });

    test('停留 + 主动切换合成权重（0~1，最大者归一为 1）', () async {
      await learner.recordDwell('front', const Duration(seconds: 1));
      await learner.recordDwell('side', const Duration(seconds: 2));
      await learner.recordManualSwitch('side');

      final Map<String, double> w = await learner.weights();
      // side 停留最长 + 被主动切过 → 满分。
      expect(w['side'], closeTo(1.0, 1e-9));
      // front 停留为最长的一半、无主动切换 → 0.7 × 0.5。
      expect(w['front'], closeTo(0.35, 1e-9));
      // 未出现的 POSE → 0。
      expect(w['walking'], closeTo(0.0, 1e-9));
    });

    test('reset 清空全部学习数据', () async {
      await learner.recordDwell('front', const Duration(seconds: 3));
      await learner.recordManualSwitch('front');
      await learner.reset();
      expect(await learner.totalDwell('front'), Duration.zero);
      expect(await learner.manualSwitchCount('front'), 0);
      expect(store.values, isEmpty);
    });

    test('学习结果只落在注入的本地存储里（零网络、无外部副作用）', () async {
      await learner.recordDwell('front', const Duration(seconds: 1));
      expect(store.values.keys, hasLength(1));
      expect(store.values.keys.first, contains('pose_pref_dwell_front'));
    });
  });
}
