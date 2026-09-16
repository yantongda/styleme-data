import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/widgets/item_popup_dialog.dart';

/// ItemPopupDialog 弹窗测试（宿主环境）。
void main() {
  WardrobeItem makeItem() => WardrobeItem.create(
        name: '白衬衫',
        category: 'top',
        subcategory: 'shirt',
        color: '白',
        colorHex: '#FFFFFF',
        material: '棉',
        fit: 'regular',
        storageRoom: '主卧',
        storageFurniture: '衣柜',
        storageZone: '挂区',
        storageLayer: '第2层',
      );

  Widget wrap() {
    return ProviderScope(
      child: MaterialApp(
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showItemPopup(context, makeItem()),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('弹窗渲染：名称/属性/按钮/进度条齐全', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('白衬衫'), findsOneWidget);
    expect(find.text('返回整体'), findsOneWidget);
    expect(find.text('换一件'), findsOneWidget);
    expect(find.text('看位置'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    // 属性标签：分类 / 颜色 / 材质 / 存放位置。
    expect(find.text('上衣'), findsOneWidget);
    expect(find.text('白'), findsWidgets);
    expect(find.text('棉'), findsOneWidget);
    expect(find.text('主卧 > 衣柜 > 挂区 > 第2层'), findsOneWidget);

    // 手动关闭（返回整体），避免遗留 Ticker。
    await tester.tap(find.text('返回整体'));
    await tester.pumpAndSettle();
    expect(find.text('白衬衫'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('5 秒倒计时自动关闭', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('白衬衫'), findsOneWidget);

    // 推进 5 秒：倒计时完成 → 自动关闭。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('白衬衫'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击弹窗暂停倒计时，再次点击继续', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 暂停：点击弹窗内容。
    await tester.tap(find.byType(ItemPopupDialog));
    await tester.pump();
    // 暂停后推进 6 秒，弹窗仍应打开。
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('白衬衫'), findsOneWidget);

    // 继续：再次点击 → 5 秒后自动关闭。
    await tester.tap(find.byType(ItemPopupDialog));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('白衬衫'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
