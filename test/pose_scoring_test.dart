import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/pose_voice_parser.dart';
import 'package:styleme/models/pose_template.dart';
import 'package:styleme/models/user_profile.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/services/pose_scorer.dart';

/// POSE 评分引擎 + 语音指令解析测试（**纯逻辑、无 DB / 无 UI 依赖**）。
void main() {
  WardrobeItem item(
    String id,
    String category,
    String subcategory, {
    String name = '',
  }) {
    final DateTime now = DateTime(2026, 9, 16);
    return WardrobeItem(
      id: id,
      name: name,
      category: category,
      subcategory: subcategory,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// 梨型：臀围比胸围大 8cm。
  UserProfile pearProfile() => UserProfile.initial().copyWith(
        bust: 84,
        waist: 66,
        hip: 92,
      );

  /// 苹果型：胸围比臀围大 8cm。
  UserProfile appleProfile() => UserProfile.initial().copyWith(
        bust: 94,
        waist: 76,
        hip: 86,
      );

  group('POSE 模板表', () {
    test('共 6 个 POSE，id 唯一且中文名非空', () {
      expect(kPoseTemplates, hasLength(6));
      final Set<String> ids = <String>{};
      for (final PoseTemplate p in kPoseTemplates) {
        expect(ids.add(p.id), isTrue, reason: 'id 必须唯一：${p.id}');
        expect(p.displayName.isNotEmpty, isTrue);
        expect(p.hint.isNotEmpty, isTrue);
      }
    });

    test('poseById 命中与回退', () {
      expect(poseById('side').displayName, '微侧身');
      expect(poseByIdOrNull('not_exist'), isNull);
      // 回退到首个，保证 UI 永远有姿态。
      expect(poseById('not_exist').id, kPoseTemplates.first.id);
    });

    test('三张适配度表的取值都在 0~1', () {
      for (final PoseTemplate p in kPoseTemplates) {
        for (final double v in <double>[
          ...p.outfit.values,
          ...p.occasion.values,
          ...p.body.values,
        ]) {
          expect(v, inInclusiveRange(0.0, 1.0), reason: '${p.id} 出现越界分值 $v');
        }
      }
    });

    test('搭配特征键与模板表用同一套键', () {
      for (final PoseTemplate p in kPoseTemplates) {
        for (final String k in p.outfit.keys) {
          expect(kOutfitFeatureKeys, contains(k));
        }
      }
    });
  });

  group('搭配特征推导（OutfitFeatures）', () {
    test('连衣裙', () {
      final OutfitFeatures f = OutfitFeatures.of(
        <WardrobeItem>[item('1', 'top', '连衣裙')],
      );
      expect(f.dress, isTrue);
      expect(f.keys, contains('dress'));
    });

    test('裤装 + 上装 + 外套 可同时为真', () {
      final OutfitFeatures f = OutfitFeatures.of(<WardrobeItem>[
        item('1', 'top', 'shirt'),
        item('2', 'bottom', 'jeans'),
        item('3', 'outer', 'coat'),
        item('4', 'shoes', 'sneakers'),
      ]);
      expect(f.pants, isTrue);
      expect(f.top, isTrue);
      expect(f.outer, isTrue);
      expect(f.skirt, isFalse);
      expect(f.dress, isFalse);
      expect(f.itemCount, 4);
      expect(f.keys, <String>{'pants', 'top', 'outer'});
    });

    test('下装非裤装 → 半身裙', () {
      final OutfitFeatures f = OutfitFeatures.of(
        <WardrobeItem>[item('1', 'bottom', '半身裙')],
      );
      expect(f.skirt, isTrue);
      expect(f.pants, isFalse);
    });
  });

  group('场合与体型键', () {
    test('matchedOccasionKeys 中文包含匹配', () {
      expect(matchedOccasionKeys('通勤'), <String>['通勤']);
      expect(matchedOccasionKeys('周末约会'), <String>['约会']);
      expect(matchedOccasionKeys('通勤约会'), hasLength(2));
      expect(matchedOccasionKeys(''), isEmpty);
      expect(matchedOccasionKeys('随便'), isEmpty);
    });

    test('bodyShapeKeyFor 复用 BodyShape 推导', () {
      expect(bodyShapeKeyFor(pearProfile()), '梨型');
      expect(bodyShapeKeyFor(appleProfile()), '苹果型');
      // 数据不足返回空串（不瞎猜）。
      expect(bodyShapeKeyFor(UserProfile.initial()), '');
      expect(bodyShapeKeyFor(null), '');
    });
  });

  group('排序（rankPoses）', () {
    final List<WardrobeItem> commuteOutfit = <WardrobeItem>[
      item('1', 'top', 'shirt'),
      item('2', 'bottom', 'jeans'),
      item('3', 'outer', 'coat'),
      item('4', 'shoes', 'sneakers'),
    ];

    test('通勤 + 裤装：正面站姿最适合，约会向姿态垫底', () {
      final List<PoseScore> ranked = rankPoses(
        items: commuteOutfit,
        occasion: '通勤',
        profile: pearProfile(),
      );
      expect(ranked, hasLength(6));
      expect(ranked.first.pose.id, 'front');
      expect(ranked.last.pose.id, 'touch_hair');
    });

    test('约会 + 连衣裙：轻抚发丝最适合，正面站姿垫底', () {
      final List<PoseScore> ranked = rankPoses(
        items: <WardrobeItem>[item('1', 'top', '连衣裙')],
        occasion: '约会',
        profile: pearProfile(),
      );
      expect(ranked.first.pose.id, 'touch_hair');
      final List<String> ids = ranked.map((PoseScore s) => s.pose.id).toList();
      expect(ids.last, isNot('touch_hair'));
      // 正面站姿在约会场景应明显靠后。
      expect(ids.indexOf('front'), greaterThan(2));
    });

    test('结果是降序且稳定（同输入两次调用完全一致）', () {
      final List<PoseScore> a = rankPoses(
        items: commuteOutfit,
        occasion: '通勤',
        profile: pearProfile(),
      );
      final List<PoseScore> b = rankPoses(
        items: commuteOutfit,
        occasion: '通勤',
        profile: pearProfile(),
      );
      for (int i = 1; i < a.length; i++) {
        expect(a[i - 1].total, greaterThanOrEqualTo(a[i].total));
      }
      expect(
        a.map((PoseScore s) => s.pose.id).toList(),
        b.map((PoseScore s) => s.pose.id).toList(),
      );
    });

    test('四权重之和为 1（规格约束）', () {
      expect(
        kPoseWeightOutfit +
            kPoseWeightOccasion +
            kPoseWeightBody +
            kPoseWeightPreference,
        closeTo(1.0, 1e-9),
      );
    });

    test('分项缺失时取中性分，不把 POSE 判死', () {
      // 空衣橱 + 空场合 + 无档案 → 各分项均为中性 → 只由 POSE 声明次序稳定决定。
      final List<PoseScore> ranked = rankPoses(items: const <WardrobeItem>[]);
      for (final PoseScore s in ranked) {
        expect(s.outfit, closeTo(kPoseNeutral, 1e-9));
        expect(s.occasion, closeTo(kPoseNeutral, 1e-9));
        expect(s.body, closeTo(kPoseNeutral, 1e-9));
        expect(s.preference, closeTo(kPoseNeutralPreference, 1e-9));
      }
      // 全中性时仍是有序表（不抛异常、不留空）。
      expect(ranked, hasLength(6));
    });

    test('偏好权重按 0.20 权重影响总分（可精确验证）', () {
      final PoseScore neutral = scorePose(
        pose: poseById('walking'),
        outfitKeys: const <String>{'pants'},
        occasion: '日常',
        bodyShapeKey: '梨型',
      );
      final PoseScore boosted = scorePose(
        pose: poseById('walking'),
        outfitKeys: const <String>{'pants'},
        occasion: '日常',
        bodyShapeKey: '梨型',
        preferenceWeights: const <String, double>{'walking': 1.0},
      );
      // 偏好从 0.5 → 1.0，总分应恰好增加 0.20 × 0.5 = 0.10。
      expect(boosted.total - neutral.total, closeTo(0.10, 1e-9));
      expect(boosted.preference, 1.0);
    });

    test('偏好可以改变排序（学习生效）', () {
      final List<PoseScore> before = rankPoses(
        items: commuteOutfit,
        occasion: '通勤',
        profile: pearProfile(),
      );
      final List<PoseScore> after = rankPoses(
        items: commuteOutfit,
        occasion: '通勤',
        profile: pearProfile(),
        preferenceWeights: const <String, double>{'walking': 1.0},
      );
      final int beforeIdx =
          before.indexWhere((PoseScore s) => s.pose.id == 'walking');
      final int afterIdx =
          after.indexWhere((PoseScore s) => s.pose.id == 'walking');
      expect(afterIdx, lessThan(beforeIdx), reason: '被偏好的 POSE 名次应上升');
    });
  });

  group('显瘦姿势选择', () {
    test('苹果型 → 微侧身（身材匹配度最高）', () {
      final List<PoseScore> ranked = rankPoses(
        items: <WardrobeItem>[item('1', 'top', 'shirt')],
        occasion: '日常',
        profile: appleProfile(),
      );
      final PoseScore? best = bestSlimmingPose(ranked);
      expect(best, isNotNull);
      expect(best!.pose.id, 'side');
      expect(best.body, closeTo(0.95, 1e-9));
    });

    test('梨型 → 微侧身同样最优', () {
      final List<PoseScore> ranked = rankPoses(
        items: <WardrobeItem>[item('1', 'bottom', 'jeans')],
        occasion: '日常',
        profile: pearProfile(),
      );
      expect(bestSlimmingPose(ranked)!.pose.id, 'side');
    });
  });

  group('POSE 语音指令解析', () {
    test('「换个姿势」→ next', () {
      expect(parsePoseVoiceCommand('换个姿势'), PoseVoiceIntent.next);
      expect(parsePoseVoiceCommand('换一个姿势'), PoseVoiceIntent.next);
      expect(parsePoseVoiceCommand('换个动作'), PoseVoiceIntent.next);
      expect(parsePoseVoiceCommand('换个 POSE'), PoseVoiceIntent.next);
    });

    test('「换个显瘦的姿势」→ slimming（不能被 next 抢走）', () {
      expect(parsePoseVoiceCommand('换个显瘦的姿势'), PoseVoiceIntent.slimming);
      expect(parsePoseVoiceCommand('换一个瘦一点的姿势'), PoseVoiceIntent.slimming);
    });

    test('「别动了」→ stop', () {
      expect(parsePoseVoiceCommand('别动了'), PoseVoiceIntent.stop);
      expect(parsePoseVoiceCommand('不要动'), PoseVoiceIntent.stop);
      expect(parsePoseVoiceCommand('暂停切换'), PoseVoiceIntent.stop);
    });

    test('「继续」→ resume', () {
      expect(parsePoseVoiceCommand('继续'), PoseVoiceIntent.resume);
      expect(parsePoseVoiceCommand('继续切换'), PoseVoiceIntent.resume);
      expect(parsePoseVoiceCommand('恢复'), PoseVoiceIntent.resume);
    });

    test('推荐类指令让行（不抢「换一套」等）', () {
      expect(parsePoseVoiceCommand('换一套'), PoseVoiceIntent.none);
      expect(parsePoseVoiceCommand('换成牛仔裤'), PoseVoiceIntent.none);
      expect(parsePoseVoiceCommand('今天穿什么'), PoseVoiceIntent.none);
      expect(parsePoseVoiceCommand('继续推荐'), PoseVoiceIntent.none);
    });

    test('无关 / 空文本 → none', () {
      expect(parsePoseVoiceCommand(''), PoseVoiceIntent.none);
      expect(parsePoseVoiceCommand('打开衣橱'), PoseVoiceIntent.none);
      expect(parsePoseVoiceCommand('这个'), PoseVoiceIntent.none);
    });

    test('播报文案', () {
      expect(poseVoiceFeedback(PoseVoiceIntent.stop), '好，姿势不动了');
      expect(poseVoiceFeedback(PoseVoiceIntent.none), '');
      expect(
        poseVoiceFeedback(PoseVoiceIntent.next, poseName: '微侧身'),
        contains('微侧身'),
      );
    });
  });
}
