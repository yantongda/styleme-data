import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/lifecycle_command_parser.dart';
import 'package:styleme/models/storage_furniture.dart';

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
    test('「外衣挂起来」→ outer→rail（挂杆）', () {
      final LifecycleParseResult r = parseLifecycleCommand('外衣挂起来');
      expect(r.intent, LifecycleIntent.categoryAssign);
      expect(r.category, 'outer');
      // 分区类型码只能取 rail/shelf/drawer/other；旧值 'hanging' 并非合法类型，
      // 导致该指令在真实数据上永远匹配不到分区（已修正为 rail）。
      expect(r.zoneType, 'rail');
    });

    test('「外套挂起来」→ outer→rail', () {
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

  group('复合指令分句解析（parseLifecycleCommands）', () {
    test('「外衣挂起来，内衣放抽屉」→ 两句都兑现（rail + drawer）', () {
      final List<LifecycleParseResult> rs =
          parseLifecycleCommands('外衣挂起来，内衣放抽屉');
      expect(rs, hasLength(2));
      expect(rs[0].intent, LifecycleIntent.categoryAssign);
      expect(rs[0].category, 'outer');
      expect(rs[0].zoneType, 'rail');
      expect(rs[1].intent, LifecycleIntent.categoryAssign);
      expect(rs[1].category, 'top');
      expect(rs[1].zoneType, 'drawer');
    });

    test('单句指令返回长度 1（向后兼容）', () {
      final List<LifecycleParseResult> rs = parseLifecycleCommands('裤子叠起来');
      expect(rs, hasLength(1));
      expect(rs.single.category, 'bottom');
      expect(rs.single.zoneType, 'shelf');
    });

    test('「还有」连接的并列句同样拆分', () {
      final List<LifecycleParseResult> rs =
          parseLifecycleCommands('外衣挂起来还有鞋子叠起来');
      expect(rs, hasLength(2));
      expect(rs[1].category, 'shoes');
      expect(rs[1].zoneType, 'shelf');
    });

    test('无命中返回空列表', () {
      expect(parseLifecycleCommands('今天穿什么'), isEmpty);
    });
  });

  group('换季收纳分区识别（findSeasonalBoxZone）', () {
    StorageZone z(String id, String name, String type) {
      final DateTime now = DateTime(2026, 9, 16);
      return StorageZone(
        id: id,
        furnitureId: 'f1',
        zoneName: name,
        zoneType: type,
        x1: 0,
        y1: 0,
        x2: 1,
        y2: 0.5,
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
      );
    }

    test('按名称命中「收纳箱」', () {
      final StorageZone? r = findSeasonalBoxZone(<StorageZone>[
        z('z1', 'A区挂杆', 'rail'),
        z('z2', '顶部收纳箱', 'other'),
      ]);
      expect(r?.id, 'z2');
    });

    test('「储物箱」「旧衣箱」同样命中', () {
      expect(
        findSeasonalBoxZone(<StorageZone>[z('z1', '床下储物箱', 'other')])?.id,
        'z1',
      );
      expect(
        findSeasonalBoxZone(<StorageZone>[z('z1', '旧衣箱', 'other')])?.id,
        'z1',
      );
    });

    test('无收纳类分区 → null（调用方退回临时收纳，不弹选择器）', () {
      expect(
        findSeasonalBoxZone(<StorageZone>[
          z('z1', 'A区挂杆', 'rail'),
          z('z2', '抽屉', 'drawer'),
        ]),
        isNull,
      );
    });

    test('storage_box 非合法分区类型：按类型永远查不到，只能按名称识别', () {
      // 回归保护：避免有人再用 findZoneByType(zones, 'storage_box')（恒为 null）。
      expect(
        findZoneByType(
          <StorageZone>[z('z1', '顶部收纳箱', 'other')],
          'storage_box',
        ),
        isNull,
      );
      expect(
        findZoneByType(<StorageZone>[z('z1', '顶部收纳箱', 'other')], 'other')
            ?.id,
        'z1',
      );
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
