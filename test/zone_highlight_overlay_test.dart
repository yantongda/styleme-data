import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/widgets/zone_highlight_overlay.dart';

/// 分区高亮叠加层 widget 测试：
/// 高亮矩形渲染（半透明填充 + 边框 + 标签）、闪烁动画、多分区多色、点击回调。
void main() {
  const List<HighlightZone> zones = <HighlightZone>[
    HighlightZone(id: 'z1', name: 'A区', x1: 0.0, y1: 0.0, x2: 1.0, y2: 0.5),
    HighlightZone(id: 'z2', name: 'B区', x1: 0.0, y1: 0.5, x2: 1.0, y2: 1.0),
  ];

  Widget wrap(Widget child) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 200, height: 260, child: child),
        ),
      ),
    );
  }

  testWidgets('高亮分区渲染：半透明填充 + 名称标签', (WidgetTester tester) async {
    ZoneHighlightOverlay.debugAspectOverride = 3 / 4;
    await tester.pumpWidget(
      wrap(
        const ZoneHighlightOverlay(
          imagePath: '/nonexistent/photo.jpg',
          zones: zones,
          highlightedIds: <String>{'z1'},
          blink: false,
          showAll: true,
        ),
      ),
    );
    await tester.pump();
    // 两个分区标签都渲染（showAll）。
    expect(find.text('A区'), findsOneWidget);
    expect(find.text('B区'), findsOneWidget);
    // 照片文件不存在 → 走 errorBuilder 占位，不抛异常。
    expect(tester.takeException(), isNull);
  });

  testWidgets('闪烁动画：highlightedIds 非空时开启 FadeTransition',
      (WidgetTester tester) async {
    ZoneHighlightOverlay.debugAspectOverride = 3 / 4;
    await tester.pumpWidget(
      wrap(
        const ZoneHighlightOverlay(
          imagePath: '/nonexistent/photo.jpg',
          zones: zones,
          highlightedIds: <String>{'z1'},
          blink: true,
          showAll: false,
        ),
      ),
    );
    await tester.pump();
    // 仅高亮分区显示。
    expect(find.text('A区'), findsOneWidget);
    expect(find.text('B区'), findsNothing);
    expect(
      find.byType(FadeTransition),
      findsWidgets,
      reason: '闪烁动画应通过 FadeTransition 实现',
    );
    // 动画推进一帧无异常。
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击分区回调携带分区 id', (WidgetTester tester) async {
    ZoneHighlightOverlay.debugAspectOverride = 3 / 4;
    String? tapped;
    await tester.pumpWidget(
      wrap(
        ZoneHighlightOverlay(
          imagePath: '/nonexistent/photo.jpg',
          zones: zones,
          blink: false,
          showAll: true,
          onZoneTap: (String id) => tapped = id,
        ),
      ),
    );
    await tester.pump();
    // 点击 B 区标签所在位置。
    await tester.tap(find.text('B区'));
    expect(tapped, 'z2');
  });

  testWidgets('归一化坐标映射：z2 的 y1=0.5 位于照片下半区',
      (WidgetTester tester) async {
    ZoneHighlightOverlay.debugAspectOverride = 3 / 4;
    await tester.pumpWidget(
      wrap(
        const ZoneHighlightOverlay(
          imagePath: '/nonexistent/photo.jpg',
          zones: zones,
          highlightedIds: <String>{'z2'},
          blink: false,
          showAll: true,
        ),
      ),
    );
    await tester.pump();
    final Rect b = tester.getRect(find.text('B区'));
    final Rect a = tester.getRect(find.text('A区'));
    expect(b.top, greaterThan(a.bottom), reason: 'B区应在 A区下方');
  });
}
