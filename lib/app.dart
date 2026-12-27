import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';

import 'models/outfit.dart';
import 'models/storage_furniture.dart';
import 'models/wardrobe_item.dart';
import 'screens/add_item_screen.dart';
import 'screens/conversation_history_screen.dart';
import 'screens/fit_preview_screen.dart';
import 'screens/first_run_guide.dart';
import 'screens/item_detail_screen.dart';
import 'screens/location_screen.dart';
import 'screens/mirror_screen.dart';
import 'screens/model_management_screen.dart';
import 'screens/organize_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/relayout_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/storage_screen.dart';
import 'screens/unified_today_screen.dart';
import 'screens/voice_capture_flow.dart';
import 'screens/voice_home_screen.dart';
import 'screens/voice_pack_screen.dart';
import 'screens/wardrobe_screen.dart';
import 'screens/zone_annotation_screen.dart';

/// 全站按钮的最小触控目标（Material 基线要求 ≥48dp）。
///
/// ⚠️ **只约束高度，绝不约束宽度**。
///
/// `ButtonStyle.minimumSize` 在 `ButtonStyleButton` 里是**强制尺寸**：
/// 渲染时执行 `constraints.constrain(minimumSize)`，把按钮尺寸钉死在
/// 该值上（不是「不小于」）。此前写成 `Size(48, 48)` 导致所有
/// `FilledButton` / `OutlinedButton` / `TextButton` 宽度被锁死为 48dp，
/// 放在 `Expanded` 或长文案场景下窄得离谱，并反过来把同一 `Row` 内
/// 兄弟 `Text` 挤到「一字一行」——即设置页大量文字竖排的根因。
///
/// 现在只给高度下限，宽度由父约束与文案决定（需要等宽并排时用
/// `Expanded`，需要撑满时用 `AppButton(expand: true)`）。
///
/// `maximumSize` 显式放开到无穷：`ButtonStyleButton` 会把
/// `minimumSize` / `maximumSize` 一并并入生效约束，若主题链上游残留
/// 了有限 `maximumSize`，会再次把按钮宽度钉死，这里一次性封死该风险。
const ButtonStyle _minTapTargetStyle = ButtonStyle(
  minimumSize: WidgetStatePropertyAll<Size>(Size(0, 48)),
  maximumSize: WidgetStatePropertyAll<Size>(Size.infinite),
);

/// 丝滑页面转场：从右轻微滑入 + 淡入（easeOutCubic 松手减速），返回时反向。
///
/// 替代 Material 默认的 Zoom 转场：滑动 + 淡入更「跟手」，配合 [ScaleTap] 的
/// 按压缩放，形成游戏般的转场手感。只动 transform/opacity（GPU 合成），60fps。
class _SilkyPageTransitionsBuilder extends PageTransitionsBuilder {
  const _SilkyPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final CurvedAnimation curve = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0.10, 0),
        end: Offset.zero,
      ).animate(curve),
      child: FadeTransition(opacity: curve, child: child),
    );
  }
}

/// 应用路由配置（go_router）。
final GoRouter appRouter = GoRouter(  // 启动页先行初始化本地加密数据库，再跳转首页。
  initialLocation: '/splash',
  routes: <RouteBase>[
    GoRoute(
      path: '/splash',
      builder: (BuildContext context, GoRouterState state) =>
          const SplashScreen(),
    ),
    GoRoute(
      path: '/',
      // 全端共享「轮廓锚点陈列 + 端侧对话」新主入口（手机 / 桌面 / 网页同构）。
      builder: (BuildContext context, GoRouterState state) =>
          const UnifiedTodayScreen(),
    ),
    GoRoute(
      path: '/voice-home',
      // 原语音首页收进二级入口，保留全部既有语音与设置能力。
      builder: (BuildContext context, GoRouterState state) =>
          const VoiceHomeScreen(),
    ),
    GoRoute(
      path: '/today',
      // 全端共享「轮廓锚点陈列 + 端侧对话」首页骨架（手机 / 桌面 / 网页同构）。
      builder: (BuildContext context, GoRouterState state) =>
          const UnifiedTodayScreen(),
    ),
    GoRoute(
      path: '/today-mirror',
      // 镜端预览：只替换中心区域为实时镜像，其余与手机 / 桌面 / 网页共用。
      builder: (BuildContext context, GoRouterState state) =>
          const UnifiedMirrorTodayScreen(),
    ),
    // 首次使用语音引导。
    GoRoute(
      path: '/onboarding',
      builder: (BuildContext context, GoRouterState state) =>
          const FirstRunGuideScreen(),
    ),
    // 语音录入向导（说一句 + 拍照 + 说位置）。
    GoRoute(
      path: '/voice-capture',
      builder: (BuildContext context, GoRouterState state) =>
          const VoiceCaptureFlowScreen(),
    ),
    // 衣橱列表（语音导航直达）。
    GoRoute(
      path: '/wardrobe',
      builder: (BuildContext context, GoRouterState state) =>
          const WardrobeScreen(),
    ),
    GoRoute(
      path: '/add',
      builder: (BuildContext context, GoRouterState state) =>
          const AddItemScreen(),
    ),
    GoRoute(
      path: '/edit/:id',
      builder: (BuildContext context, GoRouterState state) =>
          AddItemScreen(itemId: state.pathParameters['id']),
    ),
    GoRoute(
      path: '/item/:id',
      builder: (BuildContext context, GoRouterState state) =>
          ItemDetailScreen(id: state.pathParameters['id']!),
    ),
    GoRoute(
      path: '/profile',
      builder: (BuildContext context, GoRouterState state) =>
          const ProfileScreen(),
    ),
    // 位置指引：推荐确认后进入（extra 携带 Outfit）。
    GoRoute(
      path: '/location',
      builder: (BuildContext context, GoRouterState state) =>
          LocationScreen(outfit: state.extra! as Outfit),
    ),
    // 参数化试穿预览（extra 携带 List<WardrobeItem>，一套搭配的单品）。
    GoRoute(
      path: '/fit-preview',
      builder: (BuildContext context, GoRouterState state) =>
          FitPreviewScreen(items: state.extra! as List<WardrobeItem>),
    ),
    // 设置：性能模式与降级策略。
    GoRoute(
      path: '/settings',
      builder: (BuildContext context, GoRouterState state) =>
          const SettingsScreen(),
    ),
    // 模型管理：查看 / 下载 / 使用 / 删除预置大模型。
    GoRoute(
      path: '/model-management',
      builder: (BuildContext context, GoRouterState state) =>
          ModelManagementScreen(autoDownload: state.extra == true),
    ),
    // 语音包：神经音色下载 / 购买 / 试听 / 切换（购买记录仅存本机）。
    GoRoute(
      path: '/voice-packs',
      builder: (BuildContext context, GoRouterState state) =>
          const VoicePackScreen(),
    ),
    // 试衣镜模式：大屏试穿体验（未来试衣镜 APP 的基础页面）。
    GoRoute(
      path: '/mirror',
      builder: (BuildContext context, GoRouterState state) =>
          const MirrorScreen(),
    ),
    // 家具管理（衣柜/鞋柜/抽屉柜照片 + 分区标注入口）。
    GoRoute(
      path: '/storage',
      builder: (BuildContext context, GoRouterState state) =>
          const StorageScreen(),
    ),
    // 分区标注页（extra 携带 StorageFurniture）。
    GoRoute(
      path: '/storage-annotation',
      builder: (BuildContext context, GoRouterState state) =>
          ZoneAnnotationScreen(furniture: state.extra! as StorageFurniture),
    ),
    // 重新布置衣柜（重拍 + 自动检测分区 + 衣物识别 + 批量更新位置）。
    GoRoute(
      path: '/relayout',
      builder: (BuildContext context, GoRouterState state) =>
          RelayoutScreen(furniture: state.extra! as StorageFurniture),
    ),
    // 整理（衣橱生命周期：待整理 + 临时位置统一入口）。
    GoRoute(
      path: '/organize',
      builder: (BuildContext context, GoRouterState state) =>
          const OrganizeScreen(),
    ),
    // 对话记录：回看「我 ↔ App」的对话历史（本地零网络）。
    GoRoute(
      path: '/conversation-history',
      builder: (BuildContext context, GoRouterState state) =>
          const ConversationHistoryScreen(),
    ),
  ],
);

/// 应用根组件。
class StyleMeApp extends StatelessWidget {
  const StyleMeApp({super.key});

  @override
  Widget build(BuildContext context) {
    // 全站统一暖色系：暖米底 + 陶土橙主色（与设计稿 v3 / 镜端 v1 一致）。
    const Color seed = Color(0xFFC96A45);

    // 极简风格基座：主色单一（陶土橙）、装饰收敛（无阴影/tint）、
    // 状态靠主色与字重区分（focus 描边、选中填充），层级靠留白不靠线框。
    ThemeData baseTheme(Brightness brightness) {
      final ColorScheme scheme = ColorScheme.fromSeed(
        seedColor: seed,
        brightness: brightness,
      );
      return ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: brightness == Brightness.light
            ? const Color(0xFFFAF6F0)
            : const Color(0xFF24211E),
        // 触控目标兜底：Material 按钮的高度默认只有 40dp（低于 48dp 基线）。
        // 这里统一把**高度**提到 48dp，宽度交给父约束与文案，
        // 使全站所有 Button（含尚未切到 AppButton 的存量调用点）都满足
        // Material 48dp 触控基线，同时不产生「按钮宽度被锁死、挤坏同行文字」
        // 的副作用（2026-09-23 设置页竖排事故的根因）。
        filledButtonTheme: const FilledButtonThemeData(style: _minTapTargetStyle),
        outlinedButtonTheme:
            const OutlinedButtonThemeData(style: _minTapTargetStyle),
        textButtonTheme: const TextButtonThemeData(style: _minTapTargetStyle),
        // AppBar：去 tint 变色与阴影，回归纯表面色。
        appBarTheme: AppBarTheme(
          elevation: 0,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          backgroundColor: scheme.surface,
          foregroundColor: scheme.onSurface,
        ),
        // 卡片：平面色块（无阴影、无 tint），圆角统一 12。
        cardTheme: CardThemeData(
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        // 分隔线：中性淡灰细线（仅作信息行分隔，不做装饰）。
        dividerTheme: DividerThemeData(
          thickness: 1,
          color: brightness == Brightness.light
              ? Colors.black.withValues(alpha: 0.08)
              : Colors.white.withValues(alpha: 0.12),
        ),
        // 输入框：默认极淡边框，聚焦时主色描边（状态清晰可辨）。
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: scheme.outlineVariant),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: scheme.primary, width: 1.5),
          ),
        ),
        // 弹窗：统一 20 圆角、去 tint。
        dialogTheme: DialogThemeData(
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        // 页面转场：全局丝滑（slide + fade），替代默认 Zoom。
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: <TargetPlatform, PageTransitionsBuilder>{
            TargetPlatform.android: _SilkyPageTransitionsBuilder(),
            TargetPlatform.iOS: _SilkyPageTransitionsBuilder(),
            TargetPlatform.windows: _SilkyPageTransitionsBuilder(),
            TargetPlatform.macOS: _SilkyPageTransitionsBuilder(),
            TargetPlatform.linux: _SilkyPageTransitionsBuilder(),
          },
        ),
      );
    }

    return MaterialApp.router(
      title: 'StyleMe',
      debugShowCheckedModeBanner: false,
      // Material 3 主题，浅色 / 深色随系统切换。
      theme: baseTheme(Brightness.light),
      darkTheme: baseTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      // 中文优先，兼容英文。
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const <Locale>[
        Locale('zh', 'CN'),
        Locale('en', 'US'),
      ],
      routerConfig: appRouter,
    );
  }
}
