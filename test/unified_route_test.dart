// 主路由切换：/ 为全端共享陈列，旧语音首页收进 /voice-home。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:styleme/app.dart';
import 'package:styleme/core/unified/inference.dart';
import 'package:styleme/core/unified/platform.dart';
import 'package:styleme/core/unified/slot.dart';
import 'package:styleme/core/unified/wardrobe_draft.dart';
import 'package:styleme/providers/unified_provider.dart';
import 'package:styleme/screens/unified_today_screen.dart';
import 'package:styleme/widgets/unified/contour_stage.dart';

class _InstantPort implements UnifiedPlatformPort {
  @override
  Future<DeviceCapabilities> detectCapabilities() async =>
      const DeviceCapabilities(ramGb: 4, web: false);

  @override
  UnifiedStorage createStorage() => InMemoryUnifiedStorage();

  @override
  WardrobeCountSource createCountSource() => const EmptyWardrobeCountSource();

  @override
  Future<String?> pickImage() async => null;

  @override
  Future<List<int>?> pickImageBytes() async => null;

  @override
  Future<void> saveWardrobeItem(WardrobeDraft draft) async {}

  @override
  Future<Map<String, dynamic>> tagCounts() async => const {
        'total': 0,
        'by_style': {},
        'by_category': {},
        'by_color': {},
      };

  @override
  Future<List<WardrobeEntry>> entriesForSlot(OutfitSlot slot) async => const [];
}

void main() {
  testWidgets('主路由 / 指向共享陈列，/voice-home 保留旧语音首页', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    appRouter.go('/');
    await tester.pumpWidget(ProviderScope(
      overrides: [unifiedPlatformProvider.overrideWithValue(_InstantPort())],
      child: const StyleMeApp(),
    ));
    await tester.pump();
    expect(find.byType(UnifiedTodayScreen), findsOneWidget);
    expect(find.byType(ContourStage), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('今天穿这套'), findsOneWidget);
    expect(find.text('拍一张加入'), findsOneWidget);
    expect(find.text('更多'), findsWidgets);
    expect(
      appRouter.configuration.routes.any(
        (r) => r is GoRoute && r.path == '/voice-home',
      ),
      isTrue,
    );
  });
}
