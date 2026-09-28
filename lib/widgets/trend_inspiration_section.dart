import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../services/trend_inspiration_service.dart';
import '../utils/app_log.dart';
import 'app_button.dart';

/// 趋势灵感区（衣橱空态展示）。
///
/// 三种状态：
/// 1. 未开启趋势数据 → 「开启趋势推荐」引导卡片（点击跳设置）；
/// 2. 已开启但无本地数据 → 「下载趋势」引导；
/// 3. 已下载 → 趋势灵感卡片列表，每张卡片底部有「想看符合趋势的商品？」入口
///    （第二期商品推荐，当前为占位）。
///
/// 隐私边界：只读本地已下载趋势，零网络请求；趋势数据本身来自用户在设置页
/// 显式开启后的公开源 GET 下载。
class TrendInspirationSection extends ConsumerStatefulWidget {
  const TrendInspirationSection({super.key});

  @override
  ConsumerState<TrendInspirationSection> createState() =>
      _TrendInspirationSectionState();
}

class _TrendInspirationSectionState
    extends ConsumerState<TrendInspirationSection> {
  bool _loading = true;
  bool _enabled = false;
  List<TrendInspiration> _items = const <TrendInspiration>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final TrendInspirationService svc = TrendInspirationService.instance;
    final bool enabled = await svc.isEnabled();
    final List<TrendInspiration> items =
        enabled ? await svc.buildInspirations() : const <TrendInspiration>[];
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _items = items;
      _loading = false;
    });
  }

  /// 引导后回到本页时刷新（用户去设置开启趋势后返回）。
  Future<void> _refreshAfterSettings() async {
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SizedBox.shrink();
    }
    final ThemeData theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!_enabled)
          _buildEnableGuide(theme)
        else if (_items.isEmpty)
          _buildDownloadGuide(theme)
        else
          ..._items.map((TrendInspiration it) => _buildCard(theme, it)),
      ],
    );
  }

  /// 未开启趋势数据 → 引导开启（跳设置）。
  Widget _buildEnableGuide(ThemeData theme) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.trending_up, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '衣橱空着，先看看本周流行趋势？',
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '开启后仅从公开源下载流行趋势文本（GET，不携带任何个人信息），'
            '数据只存本机。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          AppButton(
            label: '开启趋势推荐',
            logName: '开启趋势推荐（空态）',
            variant: AppButtonVariant.tonal,
            onPressed: () async {
              AppLog.i('ui.tap', '空态点击开启趋势推荐 → 跳设置');
              await context.push('/settings');
              await _refreshAfterSettings();
            },
          ),
        ],
      ),
    );
  }

  /// 已开启但无本地数据 → 引导去设置下载。
  Widget _buildDownloadGuide(ThemeData theme) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('还没有趋势数据', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Text(
            '去设置 → 趋势数据 → 「立即更新」下载本周流行趋势。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          AppButton(
            label: '去下载趋势',
            logName: '去下载趋势（空态）',
            variant: AppButtonVariant.outlined,
            onPressed: () async {
              await context.push('/settings');
              await _refreshAfterSettings();
            },
          ),
        ],
      ),
    );
  }

  /// 单张趋势灵感卡片。
  Widget _buildCard(ThemeData theme, TrendInspiration it) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  it.title.isEmpty ? it.sourceLabel : it.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (it.season.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    it.season,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
            ],
          ),
          if (it.summary.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              it.summary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ],
          if (it.tags.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: it.tags
                  .take(4)
                  .map((String t) => Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          t,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ))
                  .toList(),
            ),
          ],
          const SizedBox(height: 10),
          // 第二期：商品推荐入口（当前占位）。
          Align(
            alignment: Alignment.centerRight,
            child: AppButton.compact(
              label: '想看符合趋势的商品？',
              logName: '趋势商品推荐入口',
              variant: AppButtonVariant.text,
              labelStyle: theme.textTheme.labelMedium,
              onPressed: () => _onWantProducts(theme, it),
            ),
          ),
        ],
      ),
    );
  }

  /// 「想看商品」入口：先说明隐私边界，第二期再接商品推荐。
  void _onWantProducts(ThemeData theme, TrendInspiration it) {
    AppLog.i('ui.tap', '趋势商品推荐入口点击（第二期）');
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('商品推荐即将上线：会先征得你同意，再推荐符合趋势与偏好的商品'),
      ),
    );
  }
}
