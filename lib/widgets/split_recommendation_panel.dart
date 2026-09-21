import 'package:flutter/material.dart';

import '../core/responsive.dart';
import '../models/outfit.dart';
import '../models/wardrobe_item.dart';
import 'app_button.dart';
import 'outfit_preview_card.dart';

/// 大屏（平板 / 横屏 / 试衣镜）推荐结果**左右分栏**面板。
///
/// 布局（宽 ≥600dp 时由调用方替换纵向卡片列表使用）：
/// - 左栏：选中套装的**大尺寸组合效果图** + 推荐理由；
/// - 右栏：全部套装的紧凑列表 + 「满意 / 换一套」操作；
///
/// 点击右栏某套 → 左栏效果图联动切换（选中态高亮）。
/// 手机形态不适用本组件（保持纵向卡片列表）。
class SplitRecommendationPanel extends StatefulWidget {
  final List<Outfit> outfits;

  /// 组合预览策略（低端设备自动为平铺，见 previewStrategyProvider）。
  final PreviewStrategy strategy;

  /// 「满意」：跳转位置指引。
  final VoidCallback onSatisfied;

  /// 「换一套」：重新生成推荐。
  final VoidCallback onRefresh;

  /// 查看某套详情（底部弹层）。
  final void Function(Outfit outfit) onShowDetail;

  /// 点击组合图中的单品。
  final void Function(Outfit outfit, WardrobeItem item) onShowItem;

  const SplitRecommendationPanel({
    super.key,
    required this.outfits,
    this.strategy = PreviewStrategy.composite2d,
    required this.onSatisfied,
    required this.onRefresh,
    required this.onShowDetail,
    required this.onShowItem,
  });

  @override
  State<SplitRecommendationPanel> createState() =>
      _SplitRecommendationPanelState();
}

class _SplitRecommendationPanelState extends State<SplitRecommendationPanel> {
  int _selected = 0;

  Outfit get _current => widget.outfits[_selected.clamp(0, widget.outfits.length - 1)];

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // 空列表保护：调用方通常已过滤，此处兜底避免索引越界。
    if (widget.outfits.isEmpty) {
      return const Center(child: Text('暂无推荐结果'));
    }
    final Outfit current = _current;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // ---------------- 左栏：大效果图 + 理由 ----------------
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: OutfitPreviewCard(
                  items: current.validItems,
                  strategy: widget.strategy,
                  showSaveButton: true,
                  showTryonButton: true,
                  showBeautyButton: true,
                  // 大屏主展示位启用预置模特模板背景层。
                  showModelTemplate: true,
                  onItemTap: (WardrobeItem it) =>
                      widget.onShowItem(current, it),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                current.reason,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        // ---------------- 右栏：列表 + 操作 ----------------
        Expanded(
          flex: 6,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text('为你搭配', style: theme.textTheme.titleSmall),
                  const Spacer(),
                  // 两个按钮紧邻并排 → compact（40dp），避免 48dp 命中框互相吞点击。
                  AppButton.compact(
                    label: '满意',
                    icon: Icons.check_circle_outline,
                    variant: AppButtonVariant.text,
                    onPressed: widget.onSatisfied,
                  ),
                  AppButton.compact(
                    label: '换一套',
                    icon: Icons.refresh,
                    variant: AppButtonVariant.text,
                    onPressed: widget.onRefresh,
                  ),
                ],
              ),
              Expanded(
                child: ListView.separated(
                  itemCount: widget.outfits.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (BuildContext context, int i) =>
                      RepaintBoundary(
                    child: _PanelTile(
                      outfit: widget.outfits[i],
                      strategy: widget.strategy,
                      selected: i == _selected,
                      onTap: () {
                        setState(() => _selected = i);
                        widget.onShowDetail(widget.outfits[i]);
                      },
                      onShowItem: widget.onShowItem,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 右栏单套卡片：迷你效果图 + 理由摘要 + 选中高亮。
class _PanelTile extends StatelessWidget {
  final Outfit outfit;
  final PreviewStrategy strategy;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Outfit outfit, WardrobeItem item) onShowItem;

  const _PanelTile({
    required this.outfit,
    required this.strategy,
    required this.selected,
    required this.onTap,
    required this.onShowItem,
  });

  String get _itemsSummary {
    final List<String> names = outfit.validItems
        .where((OutfitItem e) => e.item != null && e.item!.name.isNotEmpty)
        .map((OutfitItem e) => e.item!.name)
        .toList();
    return names.isEmpty ? '（未命名单品）' : names.join(' / ');
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      elevation: selected ? 2 : 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: selected
            ? BorderSide(color: theme.colorScheme.primary, width: 2)
            : BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      color: selected
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
          : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: <Widget>[
              // 迷你组合图（复用预览卡，尺寸缩小）。
              SizedBox(
                width: 76,
                height: 76,
                child: OutfitPreviewCard(
                  items: outfit.validItems,
                  height: 76,
                  strategy: strategy,
                  onItemTap: (WardrobeItem it) => onShowItem(outfit, it),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      outfit.reason,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _itemsSummary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                selected ? Icons.check_circle : Icons.chevron_right,
                size: 20,
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outline,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
