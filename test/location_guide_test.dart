import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/providers/voice_provider.dart';
import 'package:styleme/screens/location_screen.dart';

/// 位置指引图片化：语音指令解析 + 页面渲染冒烟测试。
void main() {
  WardrobeItem item(String id, String name, String category,
      {String zoneId = ''}) {
    return WardrobeItem(
      id: id,
      name: name,
      category: category,
      zoneId: zoneId,
      storageFurniture: zoneId.isEmpty ? '衣柜' : '',
      storageZone: zoneId.isEmpty ? 'B区' : '',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );
  }

  final List<WardrobeItem> ordered = <WardrobeItem>[
    item('t1', '白衬衫', 'top', zoneId: 'z1'),
    item('b1', '牛仔裤', 'bottom'),
  ];

  group('resolveZoneGuideCommand', () {
    test('「衬衫在哪」→ locate 0', () {
      final ZoneGuideCommand? cmd = VoiceNotifier.resolveZoneGuideCommand(
        '衬衫在哪',
        ordered: ordered,
        furnitureNames: const <String>['主卧衣柜', '其他'],
      );
      expect(cmd, isNotNull);
      expect(cmd!.action, ZoneGuideAction.locate);
      expect(cmd.index, 0);
    });

    test('「牛仔裤在哪里」→ locate 1', () {
      final ZoneGuideCommand? cmd = VoiceNotifier.resolveZoneGuideCommand(
        '牛仔裤在哪里',
        ordered: ordered,
        furnitureNames: const <String>['主卧衣柜', '其他'],
      );
      expect(cmd, isNotNull);
      expect(cmd!.action, ZoneGuideAction.locate);
      expect(cmd.index, 1);
    });

    test('「下一个」→ next；「上一件」→ prev', () {
      final ZoneGuideCommand? n = VoiceNotifier.resolveZoneGuideCommand(
        '下一个',
        ordered: ordered,
        furnitureNames: const <String>[],
      );
      expect(n!.action, ZoneGuideAction.next);
      final ZoneGuideCommand? p = VoiceNotifier.resolveZoneGuideCommand(
        '上一件',
        ordered: ordered,
        furnitureNames: const <String>[],
      );
      expect(p!.action, ZoneGuideAction.prev);
    });

    test('「显示衣柜」→ showFurniture（类型词匹配主卧衣柜）', () {
      final ZoneGuideCommand? cmd = VoiceNotifier.resolveZoneGuideCommand(
        '显示衣柜',
        ordered: ordered,
        furnitureNames: const <String>['主卧衣柜', '其他'],
      );
      expect(cmd, isNotNull);
      expect(cmd!.action, ZoneGuideAction.showFurniture);
      expect(cmd.furnitureKeyword, '主卧衣柜');
    });

    test('「鞋柜在哪」→ showFurniture（方位词 + 家具名匹配）', () {
      final ZoneGuideCommand? cmd = VoiceNotifier.resolveZoneGuideCommand(
        '鞋柜在哪',
        ordered: ordered,
        furnitureNames: const <String>['主卧衣柜', '玄关鞋柜'],
      );
      expect(cmd, isNotNull);
      expect(cmd!.action, ZoneGuideAction.showFurniture);
      expect(cmd.furnitureKeyword, '玄关鞋柜');
    });

    test('不相关指令 → null', () {
      expect(
        VoiceNotifier.resolveZoneGuideCommand(
          '今天穿什么',
          ordered: ordered,
          furnitureNames: const <String>[],
        ),
        isNull,
      );
    });
  });

  testWidgets('LocationScreen 渲染冒烟：无分区数据时文字兜底，不溢出',
      (WidgetTester tester) async {
    // 无 DB 环境：storageProvider/allZonesProvider 解析为空（错误态回退）。
    final Outfit outfit = Outfit(
      id: 'o1',
      items: <OutfitItem>[
        OutfitItem(itemId: 't1', item: ordered[0]),
        OutfitItem(itemId: 'b1', item: ordered[1]),
      ],
      reason: 'test',
      voiceText: 'test',
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: LocationScreen(outfit: outfit)),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // 文字兜底分组标题。
    expect(find.text('其他'), findsOneWidget);
    expect(find.text('白衬衫'), findsOneWidget);
    expect(find.text('牛仔裤'), findsOneWidget);
    expect(find.text('位置指引'), findsOneWidget);
  });
}
