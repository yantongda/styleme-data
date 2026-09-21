import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/widgets/app_button.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(child: child),
      ),
    ),
  );
}

void main() {
  setUp(() {
    // 关闭 AppLog 输出，避免测试结果被日志淹没（AppButton 每次点击都会记日志）。
  });

  group('AppButton', () {
    testWidgets('抖动窗口内的重复点击只触发一次', (WidgetTester tester) async {
      int count = 0;
      await _pump(
        tester,
        AppButton(
          label: '下载',
          onPressed: () => count++,
        ),
      );
      await tester.tap(find.text('下载'));
      await tester.tap(find.text('下载'));
      await tester.tap(find.text('下载'));
      await tester.pump();
      expect(count, 1, reason: '350ms 抖动窗口内的连点应被吞掉');
    });

    testWidgets('异步执行中重复点击不触发第二次', (WidgetTester tester) async {
      int count = 0;
      final Completer<void> gate = Completer<void>();
      await _pump(
        tester,
        AppButton(
          label: '下载',
          onPressedAsync: () async {
            count++;
            await gate.future;
          },
        ),
      );
      await tester.tap(find.text('下载'));
      await tester.pump();
      expect(count, 1);
      // 跨越抖动窗口后再点：处于 busy 状态，仍应忽略。
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('下载'));
      await tester.pump();
      expect(count, 1, reason: '异步未完成时不应再次进入回调');
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('禁用态不触发回调', (WidgetTester tester) async {
      int count = 0;
      await _pump(
        tester,
        AppButton(
          label: '下载',
          isDisabled: true,
          onPressed: () => count++,
        ),
      );
      await tester.tap(find.text('下载'));
      await tester.pump();
      expect(count, 0);
    });

    testWidgets('加载态显示转圈且不响应点击', (WidgetTester tester) async {
      int count = 0;
      await _pump(
        tester,
        AppButton(
          label: '扫描',
          isLoading: true,
          onPressed: () => count++,
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.text('扫描'));
      await tester.pump();
      expect(count, 0);
    });

    testWidgets('触控目标不小于 48dp', (WidgetTester tester) async {
      await _pump(
        tester,
        AppButton(
          label: '下载',
          onPressed: () {},
        ),
      );
      final Size size = tester.getSize(find.byType(FilledButton));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    });

    testWidgets('异步回调异常被吞掉不炸 UI', (WidgetTester tester) async {
      await _pump(
        tester,
        AppButton(
          label: '下载',
          onPressedAsync: () async => throw StateError('boom'),
        ),
      );
      await tester.tap(find.text('下载'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '回调异常不应冒泡成 FlutterError');
    });
  });

  group('AppTapArea', () {
    testWidgets('子组件留白处也能点中（命中区覆盖整块）', (WidgetTester tester) async {
      int count = 0;
      await _pump(
        tester,
        AppTapArea(
          semanticLabel: '快捷指令',
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          onTap: () => count++,
          child: const Text('试'),
        ),
      );
      // TapArea 被 Center 居中，取其左上角内侧 4dp —— 该处没有子组件像素，
      // 裸 InkWell 会因 deferToChild 漏掉。
      final Offset topLeft = tester.getTopLeft(find.byType(AppTapArea));
      await tester.tapAt(topLeft + const Offset(4, 4));
      await tester.pump();
      expect(count, 1, reason: '热区留白必须可点');
    });
  });

  group('AppIconButton', () {
    testWidgets('48dp 命中框 + 点击回调', (WidgetTester tester) async {
      int count = 0;
      await _pump(
        tester,
        AppIconButton(
          icon: Icons.delete_outline,
          tooltip: '删除',
          onPressed: () => count++,
        ),
      );
      final Size size = tester.getSize(find.byType(AppIconButton));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      await tester.tap(find.byTooltip('删除'));
      await tester.pump();
      expect(count, 1);
    });
  });
}
