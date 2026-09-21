import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/user_profile.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/services/recommendation_engine.dart';

/// 推荐引擎单元测试：规则过滤 + 本地推理链路 + JSON/ID 校验。
///
/// 依赖 LocalLlm 的 isolate 规则推理（无模型文件、无网络），宿主可跑。
void main() {
  WardrobeItem item(
    String id,
    String category,
    String subcategory, {
    String material = '',
    String season = 'all',
    String color = '黑',
  }) {
    return WardrobeItem.create(
      name: id,
      category: category,
      subcategory: subcategory,
      material: material,
      season: season,
      color: color,
    );
  }

  final UserProfile profile = UserProfile.initial();

  test('雨天不推荐皮鞋（皮革鞋）', () async {
    final WardrobeItem leather = item('l1', 'shoes', 'leather', material: '皮革');
    final WardrobeItem sneakers = item('s1', 'shoes', 'sneakers');
    final WardrobeItem top = item('t1', 'top', 'tshirt');
    final WardrobeItem bottom = item('b1', 'bottom', 'trousers');

    final RecommendationRequest request = RecommendationRequest(
      profile: profile,
      weather: '中雨 20°C',
      occasion: '通勤',
      wardrobe: <WardrobeItem>[leather, sneakers, top, bottom],
    );

    final List<Outfit> outfits =
        await RecommendationEngine.instance.recommend(request);
    expect(outfits, isNotEmpty);
    for (final Outfit outfit in outfits) {
      for (final OutfitItem e in outfit.items) {
        expect(e.itemId, isNot('l1'), reason: '雨天不应推荐皮鞋');
      }
    }
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('运动场合不推荐高跟鞋', () async {
    final WardrobeItem highheel = item('h1', 'shoes', 'highheel');
    final WardrobeItem sneakers = item('s1', 'shoes', 'sneakers');
    final WardrobeItem top = item('t1', 'top', 'tshirt');
    final WardrobeItem bottom = item('b1', 'bottom', 'shorts');

    final RecommendationRequest request = RecommendationRequest(
      profile: profile,
      weather: '晴 25°C',
      occasion: '运动',
      wardrobe: <WardrobeItem>[highheel, sneakers, top, bottom],
    );

    final List<Outfit> outfits =
        await RecommendationEngine.instance.recommend(request);
    expect(outfits, isNotEmpty);
    for (final Outfit outfit in outfits) {
      for (final OutfitItem e in outfit.items) {
        expect(e.itemId, isNot('h1'), reason: '运动场合不应推荐高跟鞋');
      }
    }
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('夏季不推荐冬季单品（羽绒服）', () async {
    final WardrobeItem down = item('d1', 'outer', 'down', season: 'winter');
    final WardrobeItem tshirt = item('t1', 'top', 'tshirt', season: 'summer');
    final WardrobeItem bottom = item('b1', 'bottom', 'shorts', season: 'summer');
    final WardrobeItem sneakers = item('s1', 'shoes', 'sneakers', season: 'all');

    final RecommendationRequest request = RecommendationRequest(
      profile: profile,
      weather: '晴 25°C',
      occasion: '日常',
      wardrobe: <WardrobeItem>[down, tshirt, bottom, sneakers],
    );

    final List<Outfit> outfits =
        await RecommendationEngine.instance.recommend(request);
    expect(outfits, isNotEmpty);
    for (final Outfit outfit in outfits) {
      for (final OutfitItem e in outfit.items) {
        expect(e.itemId, isNot('d1'), reason: '夏季不应推荐羽绒服');
      }
    }
  }, timeout: const Timeout(Duration(seconds: 10)));

  // 回归：真实缺陷。冬季单品被季节规则正确排除后，剩余候选只剩
  // top/bottom/shoes 三个分类 —— 组套本可成立；但一旦衣橱被压成**单一分类**
  // （此处仅 top），LocalLlm.buildRuleOutfits 的 `nonEmpty.length < 2` 会返回空，
  // 使 recommend() 抛「没有生成有效推荐，请重试」。修复方式为逐级放宽季节限制。
  test('回归：季节过滤后候选不足以组套时，放宽季节而非直接失败', () async {
    // 冬季外套（应被排除）+ 两件夏季上装 → 过滤后只剩 top 单一分类。
    final WardrobeItem down = item('d1', 'outer', 'down', season: 'winter');
    final WardrobeItem tshirt = item('t1', 'top', 'tshirt', season: 'summer');
    final WardrobeItem shirt = item('t2', 'top', 'shirt', season: 'summer');

    final RecommendationRequest request = RecommendationRequest(
      profile: profile,
      weather: '晴 25°C',
      occasion: '日常',
      wardrobe: <WardrobeItem>[down, tshirt, shirt],
    );

    // 修复前：抛 RecommendationException('没有生成有效推荐，请重试')
    final List<Outfit> outfits =
        await RecommendationEngine.instance.recommend(request);
    expect(outfits, isNotEmpty, reason: '小衣橱不应直接推荐失败');
    for (final Outfit outfit in outfits) {
      expect(outfit.items, isNotEmpty);
      expect(outfit.reason, isNotEmpty);
    }
  }, timeout: const Timeout(Duration(seconds: 10)));

  // 放宽必须**有边界**：天气硬约束（高温不推羽绒服）不得因放宽季节而被绕过。
  test('回归：放宽季节不得突破天气硬约束（35°C 仍不推羽绒服）', () async {
    final WardrobeItem down = item('d1', 'outer', 'down', season: 'winter');
    final WardrobeItem coat = item('d2', 'outer', 'coat', season: 'winter');
    final WardrobeItem tshirt = item('t1', 'top', 'tshirt', season: 'summer');

    final RecommendationRequest request = RecommendationRequest(
      profile: profile,
      weather: '晴 35°C',
      occasion: '日常',
      wardrobe: <WardrobeItem>[down, coat, tshirt],
    );

    final List<Outfit> outfits =
        await RecommendationEngine.instance.recommend(request);
    for (final Outfit outfit in outfits) {
      for (final OutfitItem e in outfit.items) {
        expect(e.itemId, isNot('d1'), reason: '高温绝不能推羽绒服');
        expect(e.itemId, isNot('d2'), reason: '高温绝不能推大衣');
      }
    }
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('推荐结果：单品 ID 全部有效且在衣橱中、理由非空', () async {
    final List<WardrobeItem> wardrobe = <WardrobeItem>[
      item('t1', 'top', 'tshirt', color: '白'),
      item('t2', 'top', 'shirt', color: '蓝'),
      item('b1', 'bottom', 'trousers', color: '黑'),
      item('b2', 'bottom', 'jeans', color: '蓝'),
      item('o1', 'outer', 'jacket', color: '灰'),
      item('s1', 'shoes', 'sneakers', color: '白'),
      item('s2', 'shoes', 'leather', color: '棕', material: '皮革'),
    ];

    final RecommendationRequest request = RecommendationRequest(
      profile: profile,
      weather: '晴 25°C',
      occasion: '通勤',
      wardrobe: wardrobe,
    );

    final List<Outfit> outfits =
        await RecommendationEngine.instance.recommend(request);
    expect(outfits, isNotEmpty);
    expect(outfits.length, lessThanOrEqualTo(3));

    final Set<String> validIds =
        wardrobe.map((WardrobeItem e) => e.id).toSet();
    for (final Outfit outfit in outfits) {
      expect(outfit.items, isNotEmpty, reason: '每套至少 1 件');
      for (final OutfitItem e in outfit.items) {
        expect(validIds, contains(e.itemId), reason: '单品 ID 必须来自衣橱');
        expect(e.item, isNotNull, reason: '单品必须能匹配到衣橱记录');
      }
      expect(outfit.reason, isNotEmpty, reason: '推荐理由不能为空');
      expect(outfit.voiceText, isNotEmpty, reason: '语音播报文本不能为空');
      expect(outfit.voiceText.length, lessThanOrEqualTo(50));
    }
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('空衣橱抛「先添加单品」异常', () async {
    final RecommendationRequest request = RecommendationRequest(
      profile: profile,
      weather: '晴 25°C',
      occasion: '通勤',
      wardrobe: const <WardrobeItem>[],
    );
    expect(
      () => RecommendationEngine.instance.recommend(request),
      throwsA(isA<RecommendationException>()),
    );
  });
}
