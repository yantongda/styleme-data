import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:styleme/screens/first_run_guide.dart';
import 'package:styleme/screens/voice_capture_flow.dart';
import 'package:styleme/screens/voice_home_screen.dart';
import 'package:styleme/widgets/voice_input_bar.dart';

/// 极简语音首页渲染冒烟测试（空态，无 DB 依赖）。
void main() {
  Future<void> pumpHome(
    WidgetTester tester,
    Size logical, {
    bool onboarded = true,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      if (onboarded) 'voice_onboarded': true,
    });
    tester.view.physicalSize = logical;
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
      ProviderScope(
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('手机竖屏 360x640：极简首页无溢出（状态栏+空态+麦克风）',
      (WidgetTester tester) async {
    await pumpHome(tester, const Size(360, 640));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('月'), findsOneWidget);
    expect(find.text('晴 25°C'), findsOneWidget);
    expect(find.text('按住下方麦克风说话'), findsOneWidget);
    // 极简语音输入条（无文本框，仅麦克风）。
    expect(find.byType(VoiceInputBar), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('平板横屏 1280x800：极简首页无溢出', (WidgetTester tester) async {
    await pumpHome(tester, const Size(1280, 800));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('月'), findsOneWidget);
  });

  testWidgets('未完成引导：自动跳转 /onboarding', (WidgetTester tester) async {
    await pumpHome(tester, const Size(360, 640), onboarded: false);
    // pushReplacement 到 onboarding（stub 页面无文本，但路由已切换）。
    expect(tester.takeException(), isNull);
    // 首页已被替换：不再显示首页空态引导语。
    expect(find.text('按住下方麦克风说话'), findsNothing);
  });

  testWidgets('首次引导页渲染无溢出（欢迎步 + 跳过按钮）', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final GoRouter router = GoRouter(
      initialLocation: '/onboarding',
      routes: <RouteBase>[
        GoRoute(
          path: '/onboarding',
          builder: (_, __) => const FirstRunGuideScreen(),
        ),
        GoRoute(path: '/', builder: (_, __) => const SizedBox()),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
    expect(find.text('欢迎使用 StyleMe'), findsOneWidget);
    expect(find.text('跳过'), findsOneWidget);
  });

  testWidgets('语音录入向导渲染无溢出（描述步 + 取消按钮）', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final GoRouter router = GoRouter(
      initialLocation: '/voice-capture',
      routes: <RouteBase>[
        GoRoute(
          path: '/voice-capture',
          builder: (_, __) => const VoiceCaptureFlowScreen(),
        ),
        GoRoute(path: '/', builder: (_, __) => const SizedBox()),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
    expect(find.text('这件衣服长什么样？'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
  });
}
