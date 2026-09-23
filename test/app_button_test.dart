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

    // ------------------------------------------------------------------
    // 回归测试（2026-09-23 设置页「文字竖排成一列」事故）
    //
    // 根因：`ButtonStyle.minimumSize` 被当成 **tight 强制尺寸**使用
    // （`constraints.constrain(minimumSize)`），此前传 `Size(64, 48)` 会把
    // 按钮宽度钉死为 64dp。按钮落在 `Row` 的 `Expanded` 里时，整行宽度被
    // 二次挟持，同一 Row 内的兄弟 `Text` 只剩零星空间 → 中文按字换行。
    //
    // 这里用「按钮 + 弹性文本」同行布局复现该场景，断言文本必须拿到
    // 充足宽度（不允许出现单字宽度级别的挤压）。
    // ------------------------------------------------------------------
    testWidgets('Expanded 内不挟持父布局宽度（防止同行文本按字换行）',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              child: Row(
                children: <Widget>[
                  Expanded(
                    flex: 1,
                    child: AppButton(
                      label: '立即学习',
                      onPressed: () {},
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    flex: 1,
                    child: Text('当前模型 Qwen2.5-1.5B（预置版）'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final Size buttonSize = tester.getSize(find.byType(FilledButton));
      final Size textSize = tester.getSize(find.text('当前模型 Qwen2.5-1.5B（预置版）'));
      // 400 - 12(间距) 一分为二 ≈ 194；按钮不得退化成 64dp 固定宽。
      expect(buttonSize.width, greaterThan(150),
          reason: '按钮宽度必须跟随 Expanded，而不是被 minimumSize 钉死');
      expect(textSize.width, greaterThan(120),
          reason: '同行文本宽度不能被按钮挤压（挤压到个位数即按字换行）');
    });

    testWidgets('非 expand 时宽度由文案自然撑开，不再锁死在最小值',
        (WidgetTester tester) async {
      await _pump(
        tester,
        AppButton(
          label: '清除模型缓存',
          onPressed: () {},
        ),
      );
      final Size size = tester.getSize(find.byType(FilledButton));
      // 6 个中文 + 图标 + padding 远宽于旧的 64dp 下限。
      expect(size.width, greaterThan(64),
          reason: '宽度应随文案增长（minimumSize 不得作为 tight 尺寸）');
      expect(size.height, greaterThanOrEqualTo(48));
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
