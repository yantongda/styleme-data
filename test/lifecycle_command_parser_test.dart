import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/lifecycle_command_parser.dart';

/// [parseLifecycleCommand] 衣橱生命周期语音指令解析测试。
///
/// 覆盖规格指令：临时位置查询、「全部放回衣柜 / 全部归位」、按品类归位
/// （外衣挂起来 / 内衣放抽屉 / 裤子叠起来）、洗衣晾晒状态流转。
/// 纯 Dart 测试，无 DB 依赖。
void main() {
  group('临时位置查询', () {
    test('「临时位置里有什么」→ listTemporary', () {
      final LifecycleParseResult r = parseLifecycleCommand('临时位置里有什么');
      expect(r.intent, LifecycleIntent.listTemporary);
    });

    test('「临时放的都有哪些」→ listTemporary', () {
      expect(
        parseLifecycleCommand('临时放的都有哪些').intent,
        LifecycleIntent.listTemporary,
      );
    });

    test('「先放沙发上」是祈使句，不是查询', () {
      // 无疑问词 → 不命中查询（交给场景 E 临时放置）。
      expect(
        parseLifecycleCommand('这件外套先放沙发上').intent,
        isNot(LifecycleIntent.listTemporary),
      );
    });
  });

  group('全部放回衣柜 / 全部归位', () {
    test('「全部放回衣柜」→ restoreAll', () {
      expect(
        parseLifecycleCommand('全部放回衣柜').intent,
        LifecycleIntent.restoreAll,
      );
    });

    test('「都放回原处」→ restoreAll', () {
      expect(
        parseLifecycleCommand('都放回原处').intent,
        LifecycleIntent.restoreAll,
      );
    });

    test('「全部归位」→ restoreAll', () {
      expect(
        parseLifecycleCommand('全部归位').intent,
        LifecycleIntent.restoreAll,
      );
    });
  });

  group('按品类归位', () {
    test('「外衣挂起来」→ outer→hanging', () {
      final LifecycleParseResult r = parseLifecycleCommand('外衣挂起来');
      expect(r.intent, LifecycleIntent.categoryAssign);
      expect(r.category, 'outer');
      expect(r.zoneType, 'hanging');
    });

    test('「外套挂起来」→ outer→hanging', () {
      final LifecycleParseResult r = parseLifecycleCommand('外套挂起来');
      expect(r.intent, LifecycleIntent.categoryAssign);
      expect(r.category, 'outer');
    });

    test('「内衣放抽屉」→ top→drawer', () {
      final LifecycleParseResult r = parseLifecycleCommand('内衣放抽屉');
      expect(r.intent, LifecycleIntent.categoryAssign);
      expect(r.category, 'top');
      expect(r.zoneType, 'drawer');
    });

    test('「裤子叠起来」→ bottom→shelf', () {
      final LifecycleParseResult r = parseLifecycleCommand('裤子叠起来');
      expect(r.intent, LifecycleIntent.categoryAssign);
      expect(r.category, 'bottom');
      expect(r.zoneType, 'shelf');
    });

    test('「鞋子收进鞋盒」无动作关键词 → 不命中品类归位', () {
      expect(
        parseLifecycleCommand('鞋子收进鞋盒').intent,
        LifecycleIntent.none,
      );
    });
  });

  group('洗衣晾晒状态流转', () {
    test('「今天穿的都洗了」→ toWashing', () {
      expect(
        parseLifecycleCommand('今天穿的都洗了').intent,
        LifecycleIntent.toWashing,
      );
    });

    test('「穿过的衣服都洗了」→ toWashing', () {
      expect(
        parseLifecycleCommand('穿过的衣服都洗了').intent,
        LifecycleIntent.toWashing,
      );
    });

    test('「洗好的衣服晾起来」→ toDrying', () {
      expect(
        parseLifecycleCommand('洗好的衣服晾起来').intent,
        LifecycleIntent.toDrying,
      );
    });

    test('「昨天晾的衣服收起来」→ dryToClean', () {
      expect(
        parseLifecycleCommand('昨天晾的衣服收起来').intent,
        LifecycleIntent.dryToClean,
      );
    });

    test('「晾干的收了」→ dryToClean', () {
      expect(
        parseLifecycleCommand('晾干的收了').intent,
        LifecycleIntent.dryToClean,
      );
    });
  });

  group('未命中回退', () {
    test('「今天穿什么」→ none（非生命周期指令）', () {
      expect(parseLifecycleCommand('今天穿什么').intent, LifecycleIntent.none);
    });

    test('「把蓝色衬衫放进洗衣篮」→ none（走既有洗衣篮流程）', () {
      expect(
        parseLifecycleCommand('把蓝色衬衫放进洗衣篮').intent,
        LifecycleIntent.none,
      );
    });

    test('空文本 → none', () {
      expect(parseLifecycleCommand('').intent, LifecycleIntent.none);
    });
  });

  test('categoryChineseLabel 播报文案', () {
    expect(categoryChineseLabel('outer'), '外衣');
    expect(categoryChineseLabel('top'), '上衣');
    expect(categoryChineseLabel('bottom'), '裤子');
    expect(categoryChineseLabel('shoes'), '鞋子');
    expect(categoryChineseLabel(null), '衣物');
  });
}
