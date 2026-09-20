import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';

import 'models/outfit.dart';
import 'models/storage_furniture.dart';
import 'models/wardrobe_item.dart';
import 'screens/add_item_screen.dart';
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
import 'screens/voice_capture_flow.dart';
import 'screens/voice_home_screen.dart';
import 'screens/voice_pack_screen.dart';
import 'screens/wardrobe_screen.dart';
import 'screens/zone_annotation_screen.dart';

/// 应用路由配置（go_router）。
final GoRouter _router = GoRouter(
  // 启动页先行初始化本地加密数据库，再跳转首页。
  initialLocation: '/splash',
  routes: <RouteBase>[
    GoRoute(
      path: '/splash',
      builder: (BuildContext context, GoRouterState state) =>
          const SplashScreen(),
    ),
    GoRoute(
      path: '/',
      // 极简语音首页（语音优先主界面）。
      builder: (BuildContext context, GoRouterState state) =>
          const VoiceHomeScreen(),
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
  ],
);

/// 应用根组件。
class StyleMeApp extends StatelessWidget {
  const StyleMeApp({super.key});

  @override
  Widget build(BuildContext context) {
    const Color seed = Color(0xFF6D5BD0);

    return MaterialApp.router(
      title: 'StyleMe',
      debugShowCheckedModeBanner: false,
      // Material 3 主题，浅色 / 深色随系统切换。
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.light,
        ),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          border: OutlineInputBorder(),
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          border: OutlineInputBorder(),
        ),
      ),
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
      routerConfig: _router,
    );
  }
}
