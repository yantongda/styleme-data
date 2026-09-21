import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants.dart';
import '../models/location_history.dart';
import '../models/wardrobe_item.dart';
import '../providers/location_history_provider.dart';
import '../providers/wardrobe_provider.dart';
import '../services/care_knowledge.dart';
import '../services/location_service.dart';
import '../utils/error_feedback.dart';
import '../widgets/app_button.dart';

/// 单品详情：大图 + 全部属性标签 + 存放位置 + 穿着/洗涤次数。
///
/// 支持：编辑（进入编辑页）、删除（连图清理）、标记丢失 / 找回、次数 +1。
class ItemDetailScreen extends ConsumerWidget {
  final String id;

  const ItemDetailScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<WardrobeItem>> items = ref.watch(wardrobeProvider);

    return items.when(
      loading: () => Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (Object error, _) => Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('加载失败：$error')),
      ),
      data: (List<WardrobeItem> list) {
        WardrobeItem? item;
        for (final WardrobeItem e in list) {
          if (e.id == id) {
            item = e;
            break;
          }
        }

        return Scaffold(
          appBar: AppBar(
            title: item == null ? const Text('单品') : Text(item.name.isEmpty ? '未命名单品' : item.name),
            actions: item == null
                ? null
                : <Widget>[
                    AppIconButton(
                      icon: Icons.edit_outlined,
                      tooltip: '编辑',
                      logName: '编辑单品',
                      onPressed: () => context.push('/edit/${item!.id}'),
                    ),
                  ],
          ),
          body: item == null
              ? const Center(child: Text('未找到该单品'))
              : _DetailBody(item: item),
        );
      },
    );
  }
}

/// 详情主体（独立 widget，便于在 item 非空后安全使用 ! 断言）。
class _DetailBody extends ConsumerWidget {
  final WardrobeItem item;

  const _DetailBody({required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final String? image = item.imagePath.isNotEmpty
        ? item.imagePath
        : (item.thumbPath.isNotEmpty ? item.thumbPath : null);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 大图（解码降采样到 1080px 宽，避免 4000px 原图占满内存）。
          if (image != null)
            Image.file(
              File(image),
              width: double.infinity,
              height: 320,
              fit: BoxFit.cover,
              cacheWidth: 1080,
              errorBuilder: (_, __, ___) => _placeholder(theme),
            )
          else
            _placeholder(theme),

          // 丢失横幅。
          if (!item.isActive)
            Container(
              width: double.infinity,
              color: theme.colorScheme.errorContainer,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                '该单品已标记为丢失',
                style: TextStyle(
                  color: theme.colorScheme.onErrorContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),

          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.name.isEmpty ? '未命名单品' : item.name,
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                _attributeTags(theme),
                const SizedBox(height: 20),
                _storageCard(context, theme, ref),
                const SizedBox(height: 12),
                _countsCard(theme, ref),
                const SizedBox(height: 12),
                _careCard(theme),
                const SizedBox(height: 12),
                _locationActionsCard(context, theme, ref),
                const SizedBox(height: 12),
                _historyCard(theme, ref),
                const SizedBox(height: 24),
                _actionButtons(context, theme, ref),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // -------- 属性标签 --------

  Widget _attributeTags(ThemeData theme) {
    final List<Widget> tags = <Widget>[
      _tag(theme, categoryLabel(item.category), icon: Icons.category_outlined),
      if (item.subcategory.isNotEmpty)
        _tag(theme, subcategoryLabel(item.category, item.subcategory)),
      if (item.color.isNotEmpty)
        _colorTag(theme, item.color, item.colorHex),
      if (item.material.isNotEmpty) _tag(theme, item.material),
      if (item.fit.isNotEmpty) _tag(theme, fitLabel(item.fit)),
      if (item.pattern.isNotEmpty) _tag(theme, patternLabel(item.pattern)),
      if (item.season.isNotEmpty) _tag(theme, seasonLabel(item.season)),
    ];

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: tags,
    );
  }

  Widget _tag(ThemeData theme, String text, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 14, color: theme.colorScheme.onSecondaryContainer),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSecondaryContainer),
          ),
        ],
      ),
    );
  }

  /// 颜色标签：色板圆点 + 名称。
  Widget _colorTag(ThemeData theme, String name, String hex) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: _hexToColor(hex),
              shape: BoxShape.circle,
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            name,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSecondaryContainer),
          ),
        ],
      ),
    );
  }

  // -------- 存放位置 --------

  Widget _storageCard(BuildContext context, ThemeData theme, WidgetRef ref) {
    final String path = item.storagePath;
    final bool inLaundry = _isPendingWash(ref);
    final bool inTemporary = _isTemporary(ref);
    final String statusHint = inLaundry
        ? '（待洗衣）'
        : (inTemporary ? '（临时位置）' : '');
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: <Widget>[
            Icon(
              inLaundry
                  ? Icons.local_laundry_service_outlined
                  : (inTemporary
                      ? Icons.park_outlined
                      : Icons.inventory_2_outlined),
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '当前位置',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    path.isEmpty ? '未设置' : '$path$statusHint',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            // 归位按钮（临时位置 / 洗衣篮时显示）。
            if (inLaundry || inTemporary)
              AppIconButton(
                icon: Icons.restore_outlined,
                tooltip: inLaundry ? '归位' : '归位（恢复原位置）',
                logName: '归位单品',
                onPressedAsync: () => runGuarded(
                  context,
                  () => _restoreLocation(context, ref, theme),
                  tag: 'error',
                  failureMessage: '归位失败，请稍后重试',
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 是否为「待洗衣」（最新历史为洗后归位且 note=待洗衣）。
  bool _isPendingWash(WidgetRef ref) {
    final List<LocationHistory>? hist =
        ref.watch(locationHistoryProvider(item.id)).value;
    final LocationHistory? latest =
        hist == null || hist.isEmpty ? null : hist.first;
    return latest != null &&
        latest.changeType == LocationChangeType.washReturn &&
        latest.note == '待洗衣';
  }

  /// 是否为「临时位置」（最新历史为 temporary 且去向非常规）。
  bool _isTemporary(WidgetRef ref) {
    final List<LocationHistory>? hist =
        ref.watch(locationHistoryProvider(item.id)).value;
    final LocationHistory? latest =
        hist == null || hist.isEmpty ? null : hist.first;
    return latest != null &&
        latest.changeType == LocationChangeType.temporary &&
        latest.toZoneId.isEmpty;
  }

  /// 归位：恢复到最近一次非临时/非洗衣篮位置。
  Future<void> _restoreLocation(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
  ) async {
    final bool ok = await LocationService.instance.restoreFromTemporary(item);
    if (!ok) return;
    // 刷新单品（位置字段已更新）与历史。
    ref.invalidate(wardrobeProvider);
    ref.invalidate(locationHistoryProvider(item.id));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已归位')),
      );
    }
  }

  // -------- 位置操作（临时位置 / 洗衣篮） --------

  Widget _locationActionsCard(
    BuildContext context,
    ThemeData theme,
    WidgetRef ref,
  ) {
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: <Widget>[
            Expanded(
              child: AppButton.compact(
                label: '临时位置',
                logName: '标记临时位置',
                icon: Icons.park_outlined,
                variant: AppButtonVariant.outlined,
                onPressedAsync: () => runGuarded(
                  context,
                  () => _showTemporaryPlaceSheet(context, theme, ref),
                  tag: 'error',
                  failureMessage: '标记临时位置失败，请稍后重试',
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: AppButton.compact(
                label: '放入洗衣篮',
                logName: '放入洗衣篮',
                icon: Icons.local_laundry_service_outlined,
                variant: AppButtonVariant.outlined,
                onPressedAsync: () => runGuarded(
                  context,
                  () async {
                    await LocationService.instance.addToLaundryBasket(item);
                    ref.invalidate(wardrobeProvider);
                    ref.invalidate(locationHistoryProvider(item.id));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text('已放入洗衣篮，洗好说“衣服洗好了”')),
                      );
                    }
                  },
                  tag: 'error',
                  failureMessage: '放入洗衣篮失败，请稍后重试',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 临时位置输入：说/输入位置名（如「沙发」）。
  Future<void> _showTemporaryPlaceSheet(
    BuildContext context,
    ThemeData theme,
    WidgetRef ref,
  ) async {
    final TextEditingController ctrl = TextEditingController();
    final String? place = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('临时位置'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('标记为临时位置，之后可说“归位了”恢复原位置'),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '位置名称',
                hintText: '如：沙发 / 阳台 / 床上',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消标记临时位置',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(dialogContext),
          ),
          AppButton.compact(
            label: '标记',
            logName: '确认标记临时位置',
            onPressed: () => Navigator.pop(dialogContext, ctrl.text.trim()),
          ),
        ],
      ),
    );
    if (place == null || place.isEmpty) return;
    await LocationService.instance.placeTemporary(
      item,
      placeName: place,
    );
    ref.invalidate(wardrobeProvider);
    ref.invalidate(locationHistoryProvider(item.id));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已标记为临时位置「$place」，记得归位')),
      );
    }
  }

  // -------- 护理建议 --------

  /// 护理建议卡：按单品材质匹配内置知识库（随包分发、零网络）。
  /// 未识别材质时展示通用建议，加载失败静默降级不占位。
  Widget _careCard(ThemeData theme) {
    return FutureBuilder<CareAdvice>(
      future: CareKnowledgeService.instance.adviceForAsync(
        material: item.material,
        category: item.category,
      ),
      builder: (BuildContext context, AsyncSnapshot<CareAdvice> snap) {
        if (!snap.hasData) return const SizedBox.shrink();
        return _careCardBody(theme, snap.data!);
      },
    );
  }

  Widget _careCardBody(ThemeData theme, CareAdvice advice) {
    final CareMaterialEntry? m = advice.primary;
    // 五组要点：命中材质用该材质的知识，未命中用通用兜底。
    final List<(String, IconData, List<String>)> groups = <(String, IconData, List<String>)>[
      (
        '洗涤',
        Icons.local_laundry_service_outlined,
        m != null ? m.wash : (advice.generalGroups['wash'] ?? const <String>[]),
      ),
      (
        '晾晒',
        Icons.wb_sunny_outlined,
        m != null ? m.dry : (advice.generalGroups['dry'] ?? const <String>[]),
      ),
      (
        '熨烫',
        Icons.iron,
        m != null ? m.iron : (advice.generalGroups['iron'] ?? const <String>[]),
      ),
      (
        '收纳',
        Icons.inventory_2_outlined,
        m != null ? m.store : (advice.generalGroups['store'] ?? const <String>[]),
      ),
      (
        '注意',
        Icons.warning_amber_outlined,
        m != null ? m.warn : (advice.generalGroups['warn'] ?? const <String>[]),
      ),
    ];

    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.spa_outlined,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                const Text(
                  '护理建议',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    advice.headline,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (m != null) ...<Widget>[
              if (m.summary.isNotEmpty)
                Text(
                  m.summary,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (m.washFrequency.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '建议频率：${m.washFrequency}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ] else ...<Widget>[
              Text(
                '未识别材质，以下为通用建议；请以衣物内侧洗标为准',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            for (final (String, IconData, List<String>) g in groups)
              if (g.$3.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(
                          g.$2,
                          size: 15,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${g.$1}：${g.$3.join('；')}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
            if (advice.secondary.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '混合材质：${advice.secondary.map((CareMaterialEntry e) => e.label).join(' / ')} '
                  '的要点请参考对应材质知识',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final String tip in advice.categoryTips)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '小贴士：$tip',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontStyle: FontStyle.italic,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // -------- 位置历史时间线 --------

  Widget _historyCard(ThemeData theme, WidgetRef ref) {
    final AsyncValue<List<LocationHistory>> history =
        ref.watch(locationHistoryProvider(item.id));
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.history, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                const Text(
                  '位置历史',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  '找不到衣服？看最近在哪',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            history.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
              error: (Object e, _) => Text(
                '加载失败：$e',
                style: theme.textTheme.bodySmall,
              ),
              data: (List<LocationHistory> list) {
                if (list.isEmpty) {
                  return Text(
                    '暂无位置变更记录',
                    style: theme.textTheme.bodySmall,
                  );
                }
                return Column(
                  children: <Widget>[
                    for (int i = 0; i < list.length; i++)
                      _historyTile(theme, list[i], isLatest: i == 0),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _historyTile(ThemeData theme, LocationHistory h,
      {required bool isLatest}) {
    final String typeLabel = LocationChangeType.label(h.changeType);
    final String note = h.note.isEmpty ? '' : ' · ${h.note}';
    final String date = _formatDate(h.changedAt);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              isLatest
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              size: 14,
              color: isLatest
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outline,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '$date · $typeLabel$note',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: isLatest ? FontWeight.w600 : null,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  h.describe(),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 格式化时间（yyyy-MM-dd HH:mm）。
  String _formatDate(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  // -------- 穿着 / 洗涤次数 --------

  Widget _countsCard(ThemeData theme, WidgetRef ref) {
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: <Widget>[
            Expanded(child: _countItem(theme, Icons.checkroom, '穿着', item.wearCount, ref)),
            Container(
              width: 1,
              height: 36,
              color: theme.colorScheme.outlineVariant,
            ),
            Expanded(child: _countItem(theme, Icons.local_laundry_service_outlined, '洗涤', item.washCount, ref)),
          ],
        ),
      ),
    );
  }

  Widget _countItem(
      ThemeData theme, IconData icon, String label, int count, WidgetRef ref) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Icon(icon, size: 18, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Text('$label $count 次'),
        AppIconButton(
          icon: Icons.add_circle_outline,
          tooltip: '$label +1',
          logName: '$label +1',
          iconSize: 20,
          onPressed: () {
            final WardrobeItem updated = label == '穿着'
                ? item.copyWith(wearCount: item.wearCount + 1)
                : item.copyWith(washCount: item.washCount + 1);
            ref.read(wardrobeProvider.notifier).saveItem(updated);
          },
        ),
      ],
    );
  }

  // -------- 操作按钮 --------

  Widget _actionButtons(BuildContext context, ThemeData theme, WidgetRef ref) {
    return Row(
      children: <Widget>[
        Expanded(
          child: AppButton.compact(
            label: item.isActive ? '标记丢失' : '标记找回',
            logName: item.isActive ? '标记丢失' : '标记找回',
            icon: item.isActive
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            variant: AppButtonVariant.outlined,
            onPressed: () => ref
                .read(wardrobeProvider.notifier)
                .saveItem(item.copyWith(isActive: !item.isActive)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: AppButton.compact(
            label: '编辑',
            logName: '编辑单品',
            icon: Icons.edit_outlined,
            onPressed: () => context.push('/edit/${item.id}'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: AppButton.compact(
            label: '删除',
            logName: '删除单品',
            icon: Icons.delete_outline,
            variant: AppButtonVariant.danger,
            onPressedAsync: () => runGuarded(
              context,
              () => _confirmDelete(context, ref),
              tag: 'error',
              failureMessage: '删除单品失败，请稍后重试',
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('删除单品'),
        content: const Text('确定从本地衣橱删除该单品吗？相关图片也会一并删除，此操作不可恢复。'),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消删除单品',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '删除',
            logName: '确认删除单品',
            variant: AppButtonVariant.danger,
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(wardrobeProvider.notifier).removeWithImages(item);
      if (context.mounted) context.pop();
    }
  }

  // -------- 工具 --------

  Widget _placeholder(ThemeData theme) {
    return Container(
      width: double.infinity,
      height: 260,
      color: theme.colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.checkroom_outlined, size: 48)),
    );
  }

  Color _hexToColor(String hex) {
    final String cleaned = hex.replaceFirst('#', '');
    final int? value = int.tryParse(cleaned, radix: 16);
    if (value == null) return Colors.grey;
    return Color(0xFF000000 | value);
  }
}
