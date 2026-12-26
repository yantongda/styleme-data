/// 全端共享的「今天穿这套」页面（手机 / 桌面 / 网页同一实现）。
library;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/unified/controller.dart';
import '../core/unified/intake.dart';
import '../core/unified/platform.dart';
import '../core/unified/slot.dart';
import '../core/unified/wardrobe_draft.dart';
import '../providers/unified_provider.dart';
import '../widgets/unified/contour_stage.dart';
import '../widgets/unified/mirror_center_stage.dart';

class UnifiedTodayScreen extends ConsumerWidget {
  const UnifiedTodayScreen({super.key});

  static Future<void> captureAndRefresh(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final controller = ref.read(unifiedControllerProvider);
    final port = ref.read(unifiedPlatformProvider);
    final service = WardrobeIntakeService(port: port);
    final draft = await service.captureDraft();
    if (draft == null) return;
    if (!context.mounted) return;
    final confirmed = await _confirmCategory(context, draft);
    if (confirmed == null || !context.mounted) return;
    await service.saveDraft(confirmed);
    final counts = await port.createCountSource().countsBySlot();
    controller.updateCatalog(mergeWardrobeCounts(defaultDemoCatalog(), counts));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已自动认出「${confirmed.color}·${_categoryLabel(confirmed.category)}」，小数字已更新')),
    );
  }

  static const Map<String, String> _categories = {
    'top': '上衣',
    'outer': '外套',
    'bottom': '下装',
    'shoes': '鞋',
    'accessory': '配饰',
  };

  static String _categoryLabel(String code) => _categories[code] ?? code;

  static Future<WardrobeDraft?> _confirmCategory(
    BuildContext context,
    WardrobeDraft draft,
  ) {
    return showModalBottomSheet<WardrobeDraft>(
      context: context,
      backgroundColor: const Color(0xFFFAF6F0),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('认出「${draft.color}」，这是哪一类？',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              const Text('猜错了点一下就改，不用填表',
                  style: TextStyle(fontSize: 13, color: Color(0xFF6E655C))),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _categories.entries.map((entry) {
                  final selected = entry.key == draft.category;
                  return ChoiceChip(
                    label: Text(entry.value),
                    selected: selected,
                    selectedColor: const Color(0xFFC96A45),
                    labelStyle: TextStyle(
                      color: selected ? Colors.white : const Color(0xFF2B2622),
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    onSelected: (_) => Navigator.of(sheetContext).pop(
                      draft.copyWith(category: entry.key),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bootstrap = ref.watch(unifiedBootstrapProvider);
    final controller = ref.watch(unifiedControllerProvider);
    final compact = MediaQuery.sizeOf(context).width < 600;

    return Scaffold(
      body: SafeArea(
        child: bootstrap.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => ContourStage(
            controller: controller,
            compact: compact,
            onCapture: () => captureAndRefresh(context, ref),
            onMore: () => context.go('/voice-home'),
          ),
          data: (_) => ContourStage(
            controller: controller,
            compact: compact,
            onCapture: () => captureAndRefresh(context, ref),
            onMore: () => context.go('/voice-home'),
          ),
        ),
      ),
    );
  }
}

/// 镜端预览页：与手机 / 桌面 / 网页共用同一套陈列、对话与小数字，
/// 只把中心区域换成实时镜面画面（无帧时自动回退轮廓）。
class UnifiedMirrorTodayScreen extends ConsumerWidget {
  const UnifiedMirrorTodayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bootstrap = ref.watch(unifiedBootstrapProvider);
    final controller = ref.watch(unifiedControllerProvider);
    return Scaffold(
      body: SafeArea(
        child: bootstrap.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => _mirrorStage(context, ref, controller),
          data: (_) => _mirrorStage(context, ref, controller),
        ),
      ),
    );
  }

  Widget _mirrorStage(
    BuildContext context,
    WidgetRef ref,
    UnifiedOutfitController controller,
  ) {
    return ContourStage(
      controller: controller,
      compact: false,
      center: buildMirrorCenterStage(),
      onCapture: () => UnifiedTodayScreen.captureAndRefresh(context, ref),
    );
  }
}
