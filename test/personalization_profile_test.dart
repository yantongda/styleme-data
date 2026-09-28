import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/personalization_profile.dart';
import 'package:styleme/models/wardrobe_item.dart';

/// 用户画像（增量归纳）的纯逻辑测试。
void main() {
  WardrobeItem item({
    String category = 'top',
    String subcategory = 'shirt',
    String color = '白',
    String material = '棉',
  }) =>
      WardrobeItem.create(
        name: '测试单品',
        category: category,
        subcategory: subcategory,
        color: color,
        colorHex: '#FFFFFF',
        material: material,
        fit: 'regular',
        storageRoom: '主卧',
        storageFurniture: '衣柜',
        storageZone: '挂区',
        storageLayer: '第2层',
      );

  group('PersonalizationProfile 增量更新', () {
    test('接受记 +1，拒绝记 -1，多次累加', () {
      final PersonalizationProfile p = PersonalizationProfile.empty()
          .update(item(color: '白'), '日常', 1.0)
          .update(item(color: '白'), '日常', 1.0)
          .update(item(color: '黑'), '日常', 0.0);

      expect(p.colorScores['白'], 2.0);
      expect(p.colorScores['黑'], -1.0);
      expect(p.feedbackCount, 3);
    });

    test('品类 / 子品类 / 材质 / 场合分别累加', () {
      final PersonalizationProfile p = PersonalizationProfile.empty()
          .update(item(category: 'top', subcategory: 'shirt', material: '棉'),
              '通勤', 1.0);

      expect(p.categoryScores['top'], 1.0);
      expect(p.subcategoryScores['shirt'], 1.0);
      expect(p.materialScores['棉'], 1.0);
      expect(p.occasionScores['通勤'], 1.0);
    });
  });

  group('PersonalizationProfile 打分', () {
    test('命中维度偏好分累加，越高越偏好', () {
      final PersonalizationProfile p = PersonalizationProfile.empty()
          .update(item(color: '白', category: 'top', subcategory: '', material: ''),
              '通勤', 1.0)
          .update(item(color: '白', category: 'top', subcategory: '', material: ''),
              '通勤', 1.0);

      // 白(+2) + top(+2) + 通勤(+2) = 6。
      expect(
        p.scoreOf(
            item(color: '白', category: 'top', subcategory: '', material: ''),
            '通勤'),
        6.0,
      );
      // 黑 + bottom + 周末：均未记录 → 0。
      expect(
        p.scoreOf(
            item(color: '黑', category: 'bottom', subcategory: '', material: ''),
            '周末'),
        0.0,
      );
    });

    test('空画像得分为 0', () {
      final PersonalizationProfile p = PersonalizationProfile.empty();
      expect(p.scoreOf(item(), '通勤'), 0.0);
      expect(p.isEmpty, isTrue);
    });
  });

  group('PersonalizationProfile 序列化', () {
    test('toJson / fromJson 往返', () {
      final PersonalizationProfile p = PersonalizationProfile.empty()
          .update(item(color: '白', material: '棉'), '通勤', 1.0);
      final PersonalizationProfile q =
          PersonalizationProfile.fromJson(p.toJson());
      expect(q.colorScores, p.colorScores);
      expect(q.materialScores, p.materialScores);
      expect(q.occasionScores, p.occasionScores);
      expect(q.feedbackCount, p.feedbackCount);
    });
  });

  group('PersonalizationProfile 归纳摘要', () {
    test('空画像给占位文案', () {
      expect(PersonalizationProfile.empty().summary(), '暂无偏好画像');
    });

    test('有偏好时输出可读摘要', () {
      final PersonalizationProfile p = PersonalizationProfile.empty()
          .update(item(color: '白', material: '棉'), '通勤', 1.0);
      expect(p.summary(), contains('白'));
      expect(p.summary(), contains('棉'));
      expect(p.summary(), contains('通勤'));
    });
  });
}
