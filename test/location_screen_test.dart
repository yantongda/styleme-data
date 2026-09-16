import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/screens/location_screen.dart';
import 'package:styleme/widgets/outfit_preview_card.dart';

/// LocationScreen 渲染测试（宿主环境，无真实图片走占位）。
void main() {
  Outfit makeOutfit() {
    WardrobeItem make(String category, String sub, String storage) {
      final List<String> parts = storage.split('>');
      return WardrobeItem.create(
        name: sub,
        category: category,
        subcategory: sub,
        color: '黑',
        storageRoom: parts.isNotEmpty ? parts[0] : '',
        storageFurniture: parts.length > 1 ? parts[1] : '',
        storageZone: parts.length > 2 ? parts[2] : '',
        storageLayer: parts.length > 3 ? parts[3] : '',
      );
    }

    final List<OutfitItem> items = <OutfitItem>[
      OutfitItem(
        itemId: 's1',
        item: make('shoes', 'sneakers', '玄关>鞋柜>下层>第2层'),
      ),
      OutfitItem(
        itemId: 't1',
        item: make('top', 'tshirt', '主卧>衣柜>挂区>第1层'),
      ),
      OutfitItem(
        itemId: 'b1',
        item: make('bottom', 'trousers', '主卧>衣柜>叠放区>第2层'),
      ),
      OutfitItem(
        itemId: 'o1',
        item: make('outer', 'jacket', '主卧>衣柜>挂区>第1层'),
      ),
    ];
    return Outfit(id: 'o1', items: items, reason: '理由', voiceText: '播报');
  }

  Widget wrap(Outfit outfit) {
    return ProviderScope(
      child: MaterialApp(
        home: LocationScreen(outfit: outfit),
      ),
    );
  }

  testWidgets('页面渲染：组合图 + 编号圆点 + 列表（穿戴顺序）', (WidgetTester tester) async {
    await tester.pumpWidget(wrap(makeOutfit()));
    await tester.pump();

    // 标题与重复播报按钮。
    expect(find.text('位置指引'), findsOneWidget);
    expect(find.text('重复播报'), findsOneWidget);

    // 组合效果图 + 模板槽位常量存在。
    expect(find.byType(OutfitPreviewCard), findsOneWidget);
    expect(kOutfitSlots.length, 5);

    // 编号圆点：顶部 + 列表各一组（1~4；该组合无配饰）。
    for (int i = 1; i <= 4; i++) {
      expect(find.text('$i'), findsNWidgets(2),
          reason: '编号 $i 应同时出现在顶部圆点与列表项');
    }

    // 列表项名称与存放位置（图片化改造后：无 zone_id 的单品归入「其他」分组，
    // 文字兜底直接展示 storagePath，不再带「存放位置：」前缀）。
    expect(find.text('tshirt'), findsOneWidget);
    expect(find.text('trousers'), findsOneWidget);
    expect(find.text('jacket'), findsOneWidget);
    expect(find.text('sneakers'), findsOneWidget);
    expect(find.text('主卧 > 衣柜 > 叠放区 > 第2层'), findsOneWidget);
    expect(find.text('玄关 > 鞋柜 > 下层 > 第2层'), findsOneWidget);
    // 全部单品未关联 zone_id → 归入文字兜底「其他」分组。
    expect(find.text('其他'), findsOneWidget);
    expect(find.text('未关联分区照片，以下为文字位置'), findsOneWidget);

    // 穿戴顺序：上装(top) 应在 下装/外套/鞋 之前（列表垂直位置比较）。
    final double topY = tester.getTopLeft(find.text('tshirt')).dy;
    final double shoeY = tester.getTopLeft(find.text('sneakers')).dy;
    expect(topY, lessThan(shoeY), reason: '上装应排在鞋子前面');
    expect(tester.takeException(), isNull);
  });

  testWidgets('无有效单品时显示空态', (WidgetTester tester) async {
    const Outfit empty = Outfit(
      id: 'e1',
      items: <OutfitItem>[],
      reason: 'r',
      voiceText: 'v',
    );
    await tester.pumpWidget(wrap(empty));
    await tester.pump();
    expect(find.text('没有可指引的单品'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
