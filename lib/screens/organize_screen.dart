import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants.dart';
import '../models/temporary_location.dart';
import '../models/wardrobe_item.dart';
import '../providers/voice_provider.dart';
import '../providers/wardrobe_provider.dart';
import '../services/organize_service.dart';
import '../services/temporary_location_service.dart';
import '../widgets/app_button.dart';
import '../widgets/voice_input_bar.dart';

/// 整理页（衣橱生命周期 · 统一入口）。
///
/// 合并展示：
/// - **待整理列表**：status=worn_today 的今日已穿单品；
/// - **临时位置列表**：未归位的临时位置（单品 + 临时位置名 + 原位置）。
///
/// 每行显示缩略图、名称、当前/原位置与状态；提供「全部归位」、
/// 逐件归位（清空状态 / 取消提醒）、「延后提醒」。支持语音
/// 「打开整理列表」「全部归位」「延后提醒」。
class OrganizeScreen extends ConsumerStatefulWidget {
  const OrganizeScreen({super.key});

  @override
  ConsumerState<OrganizeScreen> createState() => _OrganizeScreenState();
}

class _OrganizeScreenState extends ConsumerState<OrganizeScreen> {
  Future<OrganizeSummary>? _future;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    setState(() {
      _future = OrganizeService.instance.summarize();
    });
  }

  /// 全部归位：待整理 → clean；临时位置 → 归位 + 取消通知。
  Future<void> _returnAll() async {
    final OrganizeReturnResult r = await OrganizeService.instance.returnAll();
    if (mounted) {
      ref.invalidate(wardrobeProvider);
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已归位 ${r.total} 件（其中 ${r.returnedCount} 件临时位置）')),
      );
    }
  }

  /// 单件归位（待整理 → clean）。
  Future<void> _returnWorn(WardrobeItem item) async {
    await OrganizeService.instance.returnWornItem(item.id);
    if (mounted) {
      ref.invalidate(wardrobeProvider);
      _reload();
    }
  }

  /// 临时位置归位（标记已归位 + 取消通知）。
  Future<void> _returnTemp(TemporaryLocation record) async {
    await TemporaryLocationService.instance.returnRecord(record);
    if (mounted) {
      ref.invalidate(wardrobeProvider);
      _reload();
    }
  }

  /// 延后全部临时位置提醒（重新调度到默认提醒时间）。
  Future<void> _postponeAll() async {
    final List<(WardrobeItem, TemporaryLocation)> pending =
        await TemporaryLocationService.instance.pendingItems();
    for (final (_, TemporaryLocation r) in pending) {
      await TemporaryLocationService.instance.postpone(r);
    }
    if (mounted) {
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已延后全部归位提醒')),
      );
    }
  }

  // ==================== 语音 ====================

  Future<void> _handleFinalText(String text) async {
    if (text.isEmpty) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    ref.read(voiceProvider.notifier).consumeFinalText();
    if (text.contains('全部归位') || text.contains('都归位') || text.contains('一键归位')) {
      await _returnAll();
      _speak('已全部归位。');
      return;
    }
    if (text.contains('延后') || text.contains('等会提醒') || text.contains('晚点提醒')) {
      await _postponeAll();
      _speak('已延后提醒。');
      return;
    }
    _speak('在整理页，可以说「全部归位」或「延后提醒」。');
  }

  void _speak(String text) {
    if (text.isEmpty) return;
    ref.read(voiceProvider.notifier).speakAndUpdate(text);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(
      voiceProvider.select((VoiceState s) => s.finalText),
      (String? prev, String next) => _handleFinalText(next),
    );

    final ThemeData theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('整理'),
        actions: <Widget>[
          AppButton.compact(
            label: '全部归位',
            icon: Icons.checklist,
            variant: AppButtonVariant.text,
            // 批量归位涉及多件衣物写库，异步回调期间自动禁用 + 转圈，防止连点。
            onPressedAsync: _returnAll,
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: FutureBuilder<OrganizeSummary>(
              future: _future,
              builder: (BuildContext c, AsyncSnapshot<OrganizeSummary> snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final OrganizeSummary summary = snap.data ?? const OrganizeSummary();
                if (summary.isEmpty) {
                  return _buildEmpty(theme);
                }
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: <Widget>[
                    if (summary.wornToday.isNotEmpty) ...<Widget>[
                      _sectionTitle(theme, '待整理 · 今日已穿', summary.wornToday.length),
                      ...summary.wornToday
                          .map((WardrobeItem it) => _wornTile(theme, it)),
                      const SizedBox(height: 16),
                    ],
                    if (summary.tempLocations.isNotEmpty) ...<Widget>[
                      _sectionTitle(
                          theme, '临时位置', summary.tempLocations.length),
                      ...summary.tempLocations
                          .map((e) => _tempTile(theme, e.$1, e.$2)),
                    ],
                  ],
                );
              },
            ),
          ),
          const VoiceInputBar(showTextField: true),
        ],
      ),
    );
  }

  Widget _sectionTitle(ThemeData theme, String title, int count) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          Text(title,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          Chip(
            label: Text('$count'),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  /// 缩略图或灰色占位（无图时）。
  Widget _thumb(String thumbPath, {double size = 48}) {
    if (thumbPath.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(thumbPath),
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: 96,
          errorBuilder: (_, __, ___) => _placeholder(size),
        ),
      );
    }
    return _placeholder(size);
  }

  Widget _placeholder(double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.grey.shade300,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(Icons.checkroom, size: size * 0.6, color: Colors.grey.shade600),
      );

  Widget _wornTile(ThemeData theme, WardrobeItem it) {
    return Card(
      child: ListTile(
        leading: _thumb(it.thumbPath),
        title: Text(it.name.isEmpty ? '未命名单品' : it.name),
        subtitle: Text(
          '状态：${statusLabel(it.status)} · 位置：${it.storagePath.isEmpty ? '未设置' : it.storagePath}',
        ),
        trailing: AppButton.compact(
          label: '归位',
          variant: AppButtonVariant.filled,
          onPressedAsync: () => _returnWorn(it),
        ),
      ),
    );
  }

  Widget _tempTile(ThemeData theme, WardrobeItem it, TemporaryLocation r) {
    return Card(
      child: ListTile(
        leading: _thumb(it.thumbPath),
        title: Text(it.name.isEmpty ? '未命名单品' : it.name),
        subtitle: Text(
          '临时放在：${r.tempLocationName} · 原位置：${r.fromZoneId.isEmpty ? it.storagePath : r.fromZoneId}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AppIconButton(
              icon: Icons.schedule,
              tooltip: '延后提醒',
              onPressedAsync: () async {
                await TemporaryLocationService.instance.postpone(r);
                _reload();
              },
            ),
            AppButton.compact(
              label: '归位',
              variant: AppButtonVariant.filled,
              onPressedAsync: () => _returnTemp(r),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty(ThemeData theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(Icons.check_circle_outline,
                size: 72, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            const Text('衣橱已整齐', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(
              '没有待整理或临时放置的衣物。\n穿过的衣服或临时放置的，会出现在这里。',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            AppButton(
              label: '去衣橱看看',
              icon: Icons.checkroom,
              onPressed: () => context.push('/wardrobe'),
            ),
          ],
        ),
      ),
    );
  }
}
