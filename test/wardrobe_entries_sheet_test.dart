// 旅程节点 5/9：点小数字 → 这一类有几件 → 点某件 → 具体位置与收纳照分区高亮。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/unified/platform.dart';
import 'package:styleme/core/unified/slot.dart';
import 'package:styleme/widgets/unified/wardrobe_entries_sheet.dart';

void main() {
  testWidgets('点小数字打开件数列表，点某件看位置四行', (tester) async {
    final entries = [
      const WardrobeEntry(
        id: 'w1', name: '米色遮阳帽', color: '米',
        room: '卧室', furniture: '主衣柜', zone: '上层', layer: '第 2 层',
      ),
      const WardrobeEntry(
        id: 'w2', name: '深蓝渔夫帽', color: '蓝',
        room: '', furniture: '', zone: '', layer: '',
      ),
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showWardrobeEntriesSheet(
              context: context, slot: OutfitSlot.hat, entries: entries,
            ),
            child: const Text('打开件数'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开件数'));
    await tester.pumpAndSettle();
    expect(find.text('衣橱里 · 帽子'), findsOneWidget);
    expect(find.text('米色遮阳帽'), findsOneWidget);
    expect(find.text('深蓝渔夫帽'), findsOneWidget);

    await tester.tap(find.text('米色遮阳帽'));
    await tester.pumpAndSettle();
    expect(find.text('这件放在哪'), findsOneWidget);
    expect(find.text('卧室'), findsOneWidget);
    expect(find.text('主衣柜'), findsOneWidget);

    await tester.tap(find.byTooltip('返回件数列表'));
    await tester.pumpAndSettle();
    expect(find.text('衣橱里 · 帽子'), findsOneWidget);
  });

  testWidgets('衣橱为空时给零录入提示，不报错', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showWardrobeEntriesSheet(
              context: context, slot: OutfitSlot.bag, entries: const [],
            ),
            child: const Text('打开件数'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开件数'));
    await tester.pumpAndSettle();
    expect(find.textContaining('还没有录入'), findsOneWidget);
  });

  test('收纳照片分区数据可携带到位置视图', () {
    const e = WardrobeEntry(
      id: 'w1', name: '羊毛大衣', color: '米',
      room: '卧室', furniture: '主衣柜', zone: '挂衣区', layer: '',
      photoPath: 'C:/photos/wardrobe.png',
      zones: [ZoneRect(id: 'z1', name: '挂衣区', x1: 0.1, y1: 0.2, x2: 0.6, y2: 0.8)],
      zoneId: 'z1',
    );
    expect(e.zones.single.id, 'z1');
    expect(e.locationSummary, '卧室 · 主衣柜 · 挂衣区');
  });
}
