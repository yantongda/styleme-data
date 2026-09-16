import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/body_metrics.dart';
import '../core/responsive.dart';
import '../models/outfit.dart';
import '../models/user_profile.dart';
import '../providers/user_provider.dart';
import '../widgets/parametric_tryon_preview.dart';

/// 参数化试穿预览页。
///
/// 用「可调身材的人体轮廓 + 标准化衣物贴图」替代固定模板的组合图：
/// - 顶部：人体轮廓画布（CustomPaint）与叠加的衣物贴图；
/// - 底部：身高滑块（150~190cm）+ 单品衣长判断徽标；
/// - 身高变化实时影响轮廓比例、衣物落位与衣长结论。
///
/// 全部为本地绘制与本地图片，零网络请求。
class TryOnPreviewScreen extends ConsumerStatefulWidget {
  /// 参与试穿的单品（来自推荐结果或手动选择）。
  final List<OutfitItem> items;

  /// 标题（如推荐理由）。
  final String? title;

  const TryOnPreviewScreen({
    super.key,
    required this.items,
    this.title,
  });

  @override
  ConsumerState<TryOnPreviewScreen> createState() => _TryOnPreviewScreenState();
}

class _TryOnPreviewScreenState extends ConsumerState<TryOnPreviewScreen> {
  double? _heightCm;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<UserProfile> profileValue = ref.watch(userProvider);
    final UserProfile? profile = profileValue.asData?.value;
    final double width = MediaQuery.sizeOf(context).width;
    final bool wide = screenTypeForWidth(width) != ScreenType.phone;

    return Scaffold(
      appBar: AppBar(
        title: const Text('试穿预览'),
        actions: <Widget>[
          IconButton(
            tooltip: '重置身高',
            icon: const Icon(Icons.restart_alt_outlined),
            onPressed: () => setState(() => _heightCm = null),
          ),
        ],
      ),
      body: SafeArea(
        child: widget.items.isEmpty
            ? const Center(child: Text('没有可试穿的单品'))
            : Padding(
                padding: responsivePagePadding(context),
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Expanded(child: _buildPreview(profile)),
                          const SizedBox(width: 20),
                          SizedBox(
                            width: 260,
                            child: _buildSideInfo(theme, profile),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Expanded(child: _buildPreview(profile)),
                          const SizedBox(height: 12),
                          _buildSideInfo(theme, profile),
                        ],
                      ),
              ),
      ),
    );
  }

  Widget _buildPreview(UserProfile? profile) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Color(0xFFF7F6FD), Color(0xFFEDEBF7)],
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: ParametricTryOnPreview(
        items: widget.items,
        profile: profile,
        initialHeightCm: _heightCm,
        onHeightChanged: (double v) => _heightCm = v,
      ),
    );
  }

  /// 侧栏 / 底部信息：当前身高、参与单品列表、说明。
  Widget _buildSideInfo(ThemeData theme, UserProfile? profile) {
    final double h = _heightCm ?? profile?.height ?? BodyMetrics.kDefaultHeightCm;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('试穿参数', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          _infoRow(theme, '身高', '${h.toStringAsFixed(0)} cm'),
          if (profile?.shoulder != null)
            _infoRow(theme, '肩宽', '${profile!.shoulder!.toStringAsFixed(0)} cm'),
          if (profile?.bust != null)
            _infoRow(theme, '胸围', '${profile!.bust!.toStringAsFixed(0)} cm'),
          if (profile?.waist != null)
            _infoRow(theme, '腰围', '${profile!.waist!.toStringAsFixed(0)} cm'),
          if (profile?.hip != null)
            _infoRow(theme, '臀围', '${profile!.hip!.toStringAsFixed(0)} cm'),
          const SizedBox(height: 16),
          Text('参与试穿（${widget.items.length} 件）', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          for (final OutfitItem e in widget.items)
            if (e.item != null)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.checkroom_outlined, size: 20),
                title: Text(
                  e.item!.name.isEmpty
                      ? '${e.item!.color}${e.item!.subcategory}'
                      : e.item!.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          const SizedBox(height: 12),
          Text(
            '说明：衣物按常规成衣尺寸估算，未录入个人尺码；'
            '衣长结论供版型参考，实际以试穿为准。',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Text(label, style: theme.textTheme.bodySmall),
          const Spacer(),
          Text(value, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}
