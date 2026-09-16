import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/screens/mirror_screen.dart';

void main() {
  Future<void> pumpMirror(
    WidgetTester tester,
    Size logical,
  ) async {
    tester.view.physicalSize = logical;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: MirrorScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  // 试衣镜 = 竖屏等身长屏 9:20（设计基准）。重写后为竖屏分区布局，
  // 功能完整但镜面不可触控，交互走远场语音 + 手机遥控。

  testWidgets('试衣镜竖屏等身 720x1600 渲染无溢出', (WidgetTester tester) async {
    await pumpMirror(tester, const Size(720, 1600));
    expect(tester.takeException(), isNull);
    // 标题（状态栏区）。
    expect(find.text('试衣镜'), findsOneWidget);
    // 空态提示（效果图区）。
    expect(find.text('说句话开始搭配'), findsOneWidget);
    // 远场语音预留状态（语音区）。
    expect(find.textContaining('远场语音'), findsWidgets);
    // 大号麦克风按钮（远场语音入口，免按手）。
    expect(find.byIcon(Icons.mic), findsOneWidget);
    // 外接摄像头预留（空态）。
    expect(find.textContaining('外接摄像头'), findsWidgets);
  });

  testWidgets('试衣镜基准 900x2000（9:20 等身）渲染无溢出', (WidgetTester tester) async {
    await pumpMirror(tester, const Size(900, 2000));
    expect(tester.takeException(), isNull);
    expect(find.text('试衣镜'), findsOneWidget);
    expect(find.byIcon(Icons.mic), findsOneWidget);
  });

  testWidgets('试衣镜大屏 1080x2400 渲染无溢出', (WidgetTester tester) async {
    await pumpMirror(tester, const Size(1080, 2400));
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.mic), findsOneWidget);
  });
}
