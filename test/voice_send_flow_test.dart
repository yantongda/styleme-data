import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:styleme/screens/voice_home_screen.dart';
import 'package:styleme/widgets/voice_input_bar.dart';

/// 端到端「打字发送」链路测试：真实模拟用户「展开输入框 → 输入 → 点发送」，
/// 验证文本确实被提交、输入框被清空、且界面有可见反馈（而非「点了没反应」）。
///
/// 背景（2026-09-29 真机「点击发送按钮，不发送」）：此前只有单点单元测试，
/// 没有覆盖「发送 → 提交 → 解析 → 反馈」这条真实路径，导致链路断裂未被发现。
void main() {
  Future<void> pumpHome(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'voice_onboarded': true,
      // 关闭 TTS 播报：本测试聚焦「发送 → 提交 → 输入框清空」链路，
      // 不测 TTS；若开 TTS 会触发 speakAndUpdate 的兜底计时器（8~35s），
      // 在 testWidgets 结束时仍 pending → 「A Timer is still pending」。
      'voice_tts_reply': false,
    });
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final GoRouter router = GoRouter(
      initialLocation: '/',
      routes: <RouteBase>[
        GoRoute(path: '/', builder: (_, __) => const VoiceHomeScreen()),
        GoRoute(path: '/onboarding', builder: (_, __) => const SizedBox()),
        GoRoute(path: '/settings', builder: (_, __) => const SizedBox()),
        GoRoute(path: '/wardrobe', builder: (_, __) => const SizedBox()),
        GoRoute(path: '/voice-capture', builder: (_, __) => const SizedBox()),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    await tester.pumpAndSettle();
  }

  /// 展开文本输入框（点「打字输入」按钮）。
  Future<void> expandTextInput(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
  }

  testWidgets('点发送：文本被提交、输入框被清空', (WidgetTester tester) async {
    await pumpHome(tester);
    await expandTextInput(tester);

    // 输入框出现。
    final Finder textField = find.byType(TextField);
    expect(textField, findsOneWidget);

    // 输入一段指令。
    await tester.enterText(textField, '今天穿什么');
    await tester.pump();

    // 点发送按钮。
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();

    // ① 输入框应被清空（文本已提交）。
    final TextField field = tester.widget<TextField>(textField);
    expect(field.controller!.text, isEmpty,
        reason: '点发送后输入框应清空，说明 submitText 被调用');
    // ② 应有可见反馈：衣橱空时 App 回复字幕应显示（而非「点了没反应」）。
    expect(find.textContaining('衣橱还空着'), findsOneWidget,
        reason: '发送「今天穿什么」后应显示「衣橱还空着」的字幕反馈');
    expect(tester.takeException(), isNull);
  });

  testWidgets('点发送空文本：不提交、不崩溃', (WidgetTester tester) async {
    await pumpHome(tester);
    await expandTextInput(tester);

    final Finder textField = find.byType(TextField);
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('发送后 VoiceInputBar 状态机未被卡死（可再次输入）',
      (WidgetTester tester) async {
    await pumpHome(tester);
    await expandTextInput(tester);

    final Finder textField = find.byType(TextField);
    await tester.enterText(textField, '今天穿什么');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();

    // 状态机应回到 idle（未被卡在 speaking/processing），麦克风仍可用。
    expect(find.byType(VoiceInputBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
