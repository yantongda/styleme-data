import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/beauty_recommender.dart';

void main() {
  group('colorFamilyOfHex', () {
    test('基本色相家族', () {
      expect(colorFamilyOfHex('#FF0000'), 'red');
      expect(colorFamilyOfHex('#00FF00'), 'green');
      expect(colorFamilyOfHex('#0000FF'), 'blue');
      expect(colorFamilyOfHex('#FFFF00'), 'yellow');
      expect(colorFamilyOfHex('#800080'), 'purple');
      expect(colorFamilyOfHex('#FFA500'), 'orange');
    });

    test('黑白灰与低饱和 → neutral', () {
      expect(colorFamilyOfHex('#FFFFFF'), 'neutral');
      expect(colorFamilyOfHex('#000000'), 'neutral');
      expect(colorFamilyOfHex('#808080'), 'neutral');
      expect(colorFamilyOfHex('#D3D3D3'), 'neutral');
    });

    test('低亮度橙区 → brown（大地色系）', () {
      expect(colorFamilyOfHex('#8B4513'), 'brown');
      expect(colorFamilyOfHex('#5C4033'), 'brown');
    });

    test('红-粉边界：高亮度红区判 pink', () {
      expect(colorFamilyOfHex('#FFC0CB'), 'pink');
      expect(colorFamilyOfHex('#D96C8A'), 'pink');
      // 正红亮度低，仍为 red。
      expect(colorFamilyOfHex('#C21807'), 'red');
    });

    test('非法输入回退 neutral', () {
      expect(colorFamilyOfHex(''), 'neutral');
      expect(colorFamilyOfHex('#FFF'), 'neutral');
      expect(colorFamilyOfHex('#ZZZZZZ'), 'neutral');
      expect(colorFamilyOfHex('not-hex'), 'neutral');
    });
  });

  group('scoreEntry / reasonFor', () {
    final MakeupIdeaEntry coolLip = const MakeupIdeaEntry(
      kind: MakeupKind.lip,
      key: 't',
      label: '蓝调玫瑰红',
      hex: '#B04A5A',
      desc: '测试',
      skinTone: <String, double>{'cool': 0.95, 'neutral': 0.8, 'warm': 0.65},
      occasion: <String, double>{'约会': 0.9, '通勤': 0.85},
      avoidFamilies: <String>['red', 'pink'],
    );

    test('肤色 × 场合相乘', () {
      final (double score, bool clash) = BeautyRecommender.scoreEntry(
        coolLip,
        skinTone: 'cool',
        occasion: '约会',
        outfitFamilies: <String>{},
      );
      expect(score, closeTo(0.95 * 0.9, 0.001));
      expect(clash, isFalse);
    });

    test('服装撞色 → ×0.25 且标记 clash', () {
      final (double score, bool clash) = BeautyRecommender.scoreEntry(
        coolLip,
        skinTone: 'cool',
        occasion: '约会',
        outfitFamilies: <String>{'red'},
      );
      expect(clash, isTrue);
      expect(score, closeTo(0.95 * 0.9 * 0.25, 0.001));
    });

    test('未知肤色 / 空场合走中性默认', () {
      final (double score, _) = BeautyRecommender.scoreEntry(
        coolLip,
        skinTone: '',
        occasion: '',
        outfitFamilies: <String>{},
      );
      expect(score, closeTo(0.6 * 0.8, 0.001));
    });

    test('理由生成包含肤色与场合', () {
      final String r = BeautyRecommender.reasonFor(
        coolLip,
        skinTone: 'cool',
        occasion: '约会',
        clash: false,
      );
      expect(r, contains('很衬冷调肤色'));
      expect(r, contains('约会'));
    });

    test('撞色理由有提示', () {
      final String r = BeautyRecommender.reasonFor(
        coolLip,
        skinTone: 'cool',
        occasion: '约会',
        clash: true,
      );
      expect(r, contains('色系接近'));
    });
  });

  group('recommendFrom 端到端', () {
    final BeautyKnowledgeData data = BeautyRecommender.parse(
      File('assets/beauty/beauty_knowledge.json').readAsStringSync(),
    );

    test('撞色规避：正红服装时正红唇被压制甚至出局', () {
      final BeautyAdvice advice = BeautyRecommender.recommendFrom(
        data.products,
        skinTone: 'neutral',
        occasion: '约会',
        outfitHexes: <String>['#C21807'],
        topPerKind: 2,
      );
      expect(advice.of(MakeupKind.lip), isNotEmpty);
      for (final MakeupRecommendation r in advice.of(MakeupKind.lip)) {
        expect(
          r.entry.key,
          isNot(equals('lip_classic_red')),
          reason: '正红唇撞正红服装，不应出现在推荐前列',
        );
      }
    });

    test('冷暖肤色第一名不同（有区分度）', () {
      MakeupIdeaEntry bestFor(String tone) {
        final BeautyAdvice advice = BeautyRecommender.recommendFrom(
          data.products,
          skinTone: tone,
          occasion: '约会',
          topPerKind: 1,
        );
        return advice.of(MakeupKind.lip).first.entry;
      }

      expect(bestFor('warm').key, isNot(equals(bestFor('cool').key)));
    });

    test('每类最多 topPerKind 条且理由非空', () {
      final BeautyAdvice advice = BeautyRecommender.recommendFrom(
        data.products,
        skinTone: 'neutral',
        occasion: '通勤',
        topPerKind: 2,
      );
      for (final MakeupKind kind in MakeupKind.values) {
        expect(advice.of(kind).length, lessThanOrEqualTo(2));
        for (final MakeupRecommendation r in advice.of(kind)) {
          expect(r.reason, isNotEmpty);
          expect(r.score, greaterThanOrEqualTo(0.3));
        }
      }
    });
  });

  group('内置资产完整性', () {
    final BeautyKnowledgeData data = BeautyRecommender.parse(
      File('assets/beauty/beauty_knowledge.json').readAsStringSync(),
    );

    test('三类美妆各有 ≥4 条候选', () {
      for (final MakeupKind kind in MakeupKind.values) {
        final int n = data.products
            .where((MakeupIdeaEntry e) => e.kind == kind)
            .length;
        expect(n, greaterThanOrEqualTo(4), reason: '${kind.label}候选不足');
      }
    });

    test('每条 skinTone 三键齐全且分值在 0~1', () {
      for (final MakeupIdeaEntry e in data.products) {
        for (final String tone in <String>['cool', 'neutral', 'warm']) {
          final double? v = e.skinTone[tone];
          expect(v, isNotNull, reason: '${e.key} 缺 $tone 肤色分');
          expect(v!, inInclusiveRange(0, 1));
        }
        expect(colorFamilyOfHex(e.hex), isNot(equals('')), reason: '${e.key} hex 非法');
      }
    });

    test('端到端：暖皮+约会 vs 冷皮+约会 的第一名不同（有区分度）', () {
      // 用局部重算验证排序区分度（不依赖 rootBundle 加载状态）。
      final List<MakeupIdeaEntry> lips = data.products
          .where((MakeupIdeaEntry e) => e.kind == MakeupKind.lip)
          .toList();
      double best(String tone) {
        double s = -1;
        for (final MakeupIdeaEntry e in lips) {
          final (double score, _) = BeautyRecommender.scoreEntry(
            e,
            skinTone: tone,
            occasion: '约会',
            outfitFamilies: <String>{},
          );
          if (score > s) s = score;
        }
        return s;
      }

      expect(best('warm'), greaterThan(0.7));
      expect(best('cool'), greaterThan(0.7));
      // 冷暖最佳条目不同。
      MakeupIdeaEntry bestFor(String tone) => lips.reduce(
            (MakeupIdeaEntry a, MakeupIdeaEntry b) =>
                BeautyRecommender.scoreEntry(
                      a,
                      skinTone: tone,
                      occasion: '约会',
                      outfitFamilies: <String>{},
                    ).$1 >=
                    BeautyRecommender.scoreEntry(
                      b,
                      skinTone: tone,
                      occasion: '约会',
                      outfitFamilies: <String>{},
                    ).$1
                ? a
                : b,
          );
      expect(bestFor('warm').key, isNot(equals(bestFor('cool').key)));
    });

    test('端到端：正红服装时 avoid red 的正红唇得分低于非撞色候选', () {
      final List<MakeupIdeaEntry> lips = data.products
          .where((MakeupIdeaEntry e) => e.kind == MakeupKind.lip)
          .toList();
      double scoreOf(String key) {
        final MakeupIdeaEntry e =
            lips.firstWhere((MakeupIdeaEntry x) => x.key == key);
        return BeautyRecommender.scoreEntry(
          e,
          skinTone: 'neutral',
          occasion: '约会',
          outfitFamilies: <String>{colorFamilyOfHex('#C21807')},
        ).$1;
      }

      expect(scoreOf('lip_classic_red'), lessThan(scoreOf('lip_beansauce')));
    });
  });
}
