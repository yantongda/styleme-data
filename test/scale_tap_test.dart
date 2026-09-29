import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/widgets/scale_tap.dart';

/// [ScaleTap] 触感反馈的回归测试：按下缩放、松手弹回、点击透传、禁用透传。
///
/// 注意：测试目标必须是「参与命中测试」的组件（带颜色 / 装饰），否则透明
/// SizedBox 在 hitTest 时返回 false，Listener 收不到 pointer 事件。且 ColoredBox
/// 在 MaterialApp 里会撞上框架内部的 ColoredBox，需用 Key 精确定位。
void main() {
  const Key kTarget = Key('scale-tap-target');

  Widget target() => const ColoredBox(
        key: kTarget,
        color: Color(0xFFEEEEEE),
        child: SizedBox(width: 120, height: 120),
      );

  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(MaterialApp(home: Center(child: child)));
  }

  testWidgets('按下缩放到 pressedScale，松手弹回 1.0', (WidgetTester tester) async {
    await pump(
      tester,
      ScaleTap(child: GestureDetector(onTap: () {}, child: target())),
    );

    // 按下：目标 scale 变为 pressedScale（< 1.0）。
    final Offset center = tester.getCenter(find.byKey(kTarget));
    final TestGesture gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 10));
    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
      lessThan(1.0),
      reason: '按下时应缩放到 pressedScale',
    );

    // 松手：目标 scale 弹回 1.0。
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 10));
    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
      1.0,
      reason: '松手后应弹回 1.0',
    );
    await tester.pumpAndSettle();
  });

  testWidgets('点击回调仍透传（ScaleTap 不拦截手势）', (WidgetTester tester) async {
    int taps = 0;
    await pump(
      tester,
      ScaleTap(
        child: GestureDetector(onTap: () => taps++, child: target()),
      ),
    );
    await tester.tap(find.byKey(kTarget));
    await tester.pumpAndSettle();
    expect(taps, 1, reason: 'ScaleTap 的 Listener 不应吞掉子组件的点击');
  });

  testWidgets('enabled=false 时透传（不包缩放）', (WidgetTester tester) async {
    await pump(tester, const ScaleTap(enabled: false, child: SizedBox.shrink()));
    expect(
      find.byType(AnimatedScale),
      findsNothing,
      reason: '禁用时应直接返回 child，不包 AnimatedScale',
    );
  });
}
