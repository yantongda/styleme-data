// 换一件按当前流行与整套协调度推荐，不写死乱换。
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/unified/generated_asset_manifest.dart';
import 'package:styleme/core/unified/slot.dart';
import 'package:styleme/core/unified/trend_recommender.dart';

void main() {
  test('趋势池来自 taxonomy.json，含 8 已排期 + 12 候选风格', () {
    expect(kTrendCatalog.length, 20);
    expect(kTrendCatalog.where((s) => s.isTrend).length, 12);
    expect(kTrendCatalog.where((s) => !s.isTrend).length, 8);
  });

  test('各部位候选按流行与协调度排序且给出理由', () {
    final state = OutfitState.initial();
    for (final slot in OutfitSlot.values) {
      final cands = trendCandidatesFor(slot, state,
          now: DateTime(2026, 12, 28));
      expect(cands.length, 3);
      for (final c in cands) {
        expect(c.trend, isNotEmpty);
        expect(c.reason, contains('当下流行'));
        expect(c.reason, endsWith('。'));
        expect(c.score, greaterThan(0));
      }
      for (var i = 1; i < cands.length; i++) {
        expect(cands[i - 1].score, greaterThanOrEqualTo(cands[i].score));
      }
    }
  });

  test('60 维核心标签随授权图导出', () {
    expect(kAuthorizedCoreLabels['01-上衣'], isNotNull);
    expect(kAuthorizedCoreLabels['01-上衣']!.length, 9);
  });
}
