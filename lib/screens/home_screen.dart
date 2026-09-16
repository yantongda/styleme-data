import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants.dart';
import '../core/holidays_cn.dart';
import '../core/weather_prefs.dart';
import '../core/model_manager.dart';
import '../core/performance_settings.dart';
import '../core/personalization_service.dart';
import '../core/responsive.dart';
import '../models/outfit.dart';
import '../models/user_profile.dart';
import '../models/wardrobe_item.dart';
import '../providers/recommendation_provider.dart';
import '../providers/user_provider.dart';
import '../providers/voice_provider.dart';
import '../providers/wardrobe_provider.dart';
import '../services/recommendation_engine.dart';
import '../widgets/item_popup_dialog.dart';
import '../widgets/outfit_preview_card.dart';
import '../widgets/split_recommendation_panel.dart';
import '../widgets/voice_input_bar.dart';
import 'profile_screen.dart';
import 'tryon_preview_screen.dart';
import 'wardrobe_screen.dart';

/// 应用主页：底部导航（衣橱 / 我的）+ 推荐面板 + 语音输入栏。
///
/// 语音链路（全部本地，不联网）：长按说话 → 本地识别 → 文本进入输入框 →
/// 发送 → **推荐引擎**（规则过滤 + 本地 LLM isolate 推理）→ 推荐面板展示。
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _index = 0;
  final List<Widget> _pages = const <Widget>[
    WardrobeScreen(),
    ProfileScreen(),
  ];

  /// 消费最终文本：先尝试解析单品指令（如「看看裤子」）→ 命中打开单品弹窗；
  /// 否则解析场合 → 触发推荐引擎。
  Future<void> _handleFinalText(String text) async {
    if (text.isEmpty) return;
    final VoiceNotifier voice = ref.read(voiceProvider.notifier);
    voice.consumeFinalText();

    final List<WardrobeItem> wardrobe =
        ref.read(wardrobeProvider).value ?? const <WardrobeItem>[];
    final List<Outfit> outfits =
        ref.read(recommendationProvider).value ?? const <Outfit>[];

    // 1) 确认指令（「就这套 / 满意」）→ 跳转位置指引。
    if (text.contains('就这套') ||
        text.contains('就这') ||
        text.contains('满意') ||
        text.contains('就这样')) {
      if (outfits.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('还没有推荐，先试试「给我搭配」'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }
      if (mounted) context.push('/location', extra: outfits.first);
      return;
    }

    // 2) 单品指令（需已有推荐结果）。
    if (outfits.isNotEmpty) {
      final WardrobeItem? target = VoiceNotifier.resolveItemCommand(
        text,
        outfits: outfits,
        wardrobe: wardrobe,
      );
      if (target != null) {
        Outfit? containing;
        for (final Outfit o in outfits) {
          if (o.items.any((OutfitItem e) => e.itemId == target.id)) {
            containing = o;
            break;
          }
        }
        if (mounted) {
          showItemPopup(
            context,
            target,
            onReplace: containing == null
                ? null
                : () => _replaceInOutfit(containing!, target),
          );
        }
        return;
      }
    }

    final UserProfile profile = ref.read(userProvider).value ??
        UserProfile.initial();
    await ref.read(recommendationProvider.notifier).recommend(
          RecommendationRequest(
            profile: profile,
            weather: await WeatherPrefs.getWeather(),
            occasion: _parseOccasion(text),
            wardrobe: wardrobe,
          ),
        );
  }

  /// 「换一件」：从衣橱随机选同品类另一件替换组合中的单品，并刷新组合图。
  void _replaceInOutfit(Outfit outfit, WardrobeItem oldItem) {
    final WardrobeItem? replacement =
        _pickReplacement(oldItem, ref.read(wardrobeProvider).value ?? const []);
    if (replacement == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('没有同品类的其他单品可以替换'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    ref
        .read(recommendationProvider.notifier)
        .replaceItem(outfit.id, oldItem.id, replacement);
  }

  /// 从用户输入解析场合关键词（默认通勤）。
  String _parseOccasion(String text) {
    if (text.contains('运动') || text.contains('健身') || text.contains('跑步')) {
      return '运动';
    }
    if (text.contains('约会') ||
        text.contains('聚会') ||
        text.contains('相亲')) {
      return '约会';
    }
    if (text.contains('旅行') || text.contains('出游')) return '旅行';
    if (text.contains('居家')) return '居家';
    if (text.contains('正式') || text.contains('婚礼')) return '正式';
    return '通勤'; // 上班 / 开会 / 默认
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(
      voiceProvider.select((VoiceState s) => s.finalText),
      (String? prev, String next) => _handleFinalText(next),
    );

    final AsyncValue<UserProfile> profile = ref.watch(userProvider);
    // 横屏（高度不足 520dp）时隐藏档案摘要卡，让出纵向空间给推荐面板，
    // 避免小高度横屏溢出。
    final bool compactLandscape =
        MediaQuery.sizeOf(context).height < 520;

    return Scaffold(
      body: Column(
        children: <Widget>[
          if (_index == 0 && !compactLandscape) ...<Widget>[
            const _HomeHeader(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
              child: _ProfileSummaryCard(
                profile: profile,
                onTap: () => setState(() => _index = 1),
              ),
            ),
          ],
          Expanded(
            child: IndexedStack(
              index: _index,
              children: _pages,
            ),
          ),
          // 推荐面板（loading / 结果时显示，空闲不占空间）。
          _RecommendationPanel(showProfile: _index == 0 && !compactLandscape),
          // 底部语音输入栏（固定）。
          const VoiceInputBar(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (int i) => setState(() => _index = i),
        destinations: const <Widget>[
          NavigationDestination(
            icon: Icon(Icons.checkroom_outlined),
            selectedIcon: Icon(Icons.checkroom),
            label: '衣橱',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: '我的',
          ),
        ],
      ),
    );
  }
}

// ==================== 工具函数 ====================

/// 从衣橱中随机选取同品类的另一件在柜单品（排除自身）；无则返回 null。
WardrobeItem? _pickReplacement(WardrobeItem oldItem, List<WardrobeItem> wardrobe) {
  final List<WardrobeItem> same = wardrobe
      .where((WardrobeItem e) =>
          e.category == oldItem.category &&
          e.id != oldItem.id &&
          e.isActive)
      .toList();
  if (same.isEmpty) return null;
  return same[Random().nextInt(same.length)];
}

// ==================== 推荐面板 ====================

/// 推荐面板：加载动画 / 错误重试 / 结果展示。
///
/// 结果展示按屏幕宽度自适应：
/// - 手机（<600dp）：纵向卡片列表（横向滑动）；
/// - 大屏 / 平板（≥600dp）：左右分栏（左效果图、右单品列表 + 操作）。
/// 面板高度随可用纵向空间收缩，横屏小高度下不溢出。
class _RecommendationPanel extends ConsumerWidget {
  /// 是否在页面上方展示了档案摘要卡（用于精确预留高度）。
  final bool showProfile;

  const _RecommendationPanel({required this.showProfile});

  /// 面板高度：从屏幕高度扣除语音栏(≈70) + 底部导航(≈80) + 档案卡(≈150)
  /// 后取剩余，并限制在安全区间；横屏自动压缩。
  static double _panelHeight(double screenH, bool showProfile) {
    final double reserved = 178 + (showProfile ? 150 : 0);
    return (screenH - reserved).clamp(150.0, 380.0);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<Outfit>> state = ref.watch(recommendationProvider);

    return state.when(
      loading: () {
        // 监听模型加载进度：LLM 模型首次推荐时懒加载，进度驱动确定性进度条；
        // 规则推理兜底时无真实模型加载，回退为不确定圆形进度动画。
        final ModelLoadState llm = ref.watch(modelManagerProvider).stateOf(ModelType.llm);
        final bool showModelProgress = llm.status == ModelLoadStatus.loading &&
            llm.progress > 0 &&
            llm.progress < 1;
        return Container(
          height: 150,
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (showModelProgress)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    children: <Widget>[
                      LinearProgressIndicator(value: llm.progress),
                      const SizedBox(height: 10),
                      Text(
                        '正在加载推荐模型…',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                )
              else
                const SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              const SizedBox(height: 12),
              Text(
                showModelProgress ? '模型准备中，马上为你搭配…' : '正在为你搭配…',
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        );
      },
      error: (Object e, StackTrace st) => Container(
        height: 120,
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: <Widget>[
            Icon(Icons.error_outline, color: theme.colorScheme.error),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '搭配失败：$e',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: theme.colorScheme.onErrorContainer),
              ),
            ),
            TextButton(
              onPressed: () =>
                  ref.read(recommendationProvider.notifier).refresh(),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
      data: (List<Outfit> outfits) {
        if (outfits.isEmpty) return const SizedBox.shrink();
        final Size size = MediaQuery.sizeOf(context);
        final bool isWide = size.width >= 600;
        final double height = _panelHeight(size.height, showProfile);

        return Container(
          height: height,
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: isWide
              ? SplitRecommendationPanel(
                  outfits: outfits,
                  strategy: ref.watch(previewStrategyProvider),
                  onSatisfied: () {
                    // 个性化：接受当前第一套（整组正向样本）。
                    _recordAccept(ref, outfits.first);
                    context.push('/location', extra: outfits.first);
                  },
                  onRefresh: () {
                    // 个性化：拒绝当前全部推荐（整组负向样本）。
                    _recordRejectAll(ref, outfits);
                    ref.read(recommendationProvider.notifier).refresh();
                  },
                  onShowDetail: (Outfit o) => _showOutfitDetail(context, ref, o),
                  onShowItem: (Outfit o, WardrobeItem item) {
                    showItemPopup(
                      context,
                      item,
                      onReplace: () =>
                          _replaceInOutfit(context, ref, o, item),
                    );
                  },
                )
              : _buildPhoneLayout(context, ref, theme, outfits),
        );
      },
    );
  }

  /// 手机布局：标题行 + 横向滑动的组合卡片列表。
  Widget _buildPhoneLayout(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
    List<Outfit> outfits,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              '为你搭配',
              style: theme.textTheme.titleSmall?.copyWith(
                fontSize:
                    (theme.textTheme.titleSmall?.fontSize ?? 14) *
                        responsiveFontScale(context),
              ),
            ),
            const Spacer(),
            // 满意：接受反馈 + 跳转位置指引（按穿戴顺序播报存放位置）。
            TextButton.icon(
              onPressed: () {
                _recordAccept(ref, outfits.first);
                context.push('/location', extra: outfits.first);
              },
              icon: const Icon(Icons.check_circle_outline, size: 18),
              label: const Text('满意'),
            ),
            TextButton.icon(
              onPressed: () {
                _recordRejectAll(ref, outfits);
                ref.read(recommendationProvider.notifier).refresh();
              },
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('换一套'),
            ),
          ],
        ),
        Expanded(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: outfits.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (BuildContext context, int i) {
              final Outfit outfit = outfits[i];
              // 组合卡独立 RepaintBoundary，横向滚动重绘隔离。
              return RepaintBoundary(
                child: _OutfitCard(
                  outfit: outfit,
                  // 按设备等级选择组合预览策略（低端→平铺）。
                  strategy: ref.watch(previewStrategyProvider),
                  onTap: () => _showOutfitDetail(context, ref, outfit),
                  onShowItem: (WardrobeItem item) {
                    showItemPopup(
                      context,
                      item,
                      onReplace: () =>
                          _replaceInOutfit(context, ref, outfit, item),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// 「换一件」：从衣橱随机选同品类另一件替换组合中的单品，并刷新组合图。
  void _replaceInOutfit(
    BuildContext context,
    WidgetRef ref,
    Outfit outfit,
    WardrobeItem oldItem,
  ) {
    final WardrobeItem? replacement =
        _pickReplacement(oldItem, ref.read(wardrobeProvider).value ?? const []);
    if (replacement == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('没有同品类的其他单品可以替换'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    // 个性化：被换掉的单品记负向，替换件记正向。
    PersonalizationService.instance.recordReplace(
      oldItem,
      replacement,
      ref.read(recommendationProvider.notifier).lastOccasion,
    );
    ref
        .read(recommendationProvider.notifier)
        .replaceItem(outfit.id, oldItem.id, replacement);
  }

  /// 个性化：接受反馈（整组正向样本）。fire-and-forget（本地落盘，无阻塞）。
  void _recordAccept(WidgetRef ref, Outfit outfit) {
    final List<WardrobeItem> items = outfit.validItems
        .map((OutfitItem e) => e.item)
        .whereType<WardrobeItem>()
        .toList();
    if (items.isEmpty) return;
    PersonalizationService.instance.recordAccept(
      items,
      ref.read(recommendationProvider.notifier).lastOccasion,
    );
  }

  /// 个性化：拒绝当前全部推荐（整组负向样本）。
  void _recordRejectAll(WidgetRef ref, List<Outfit> outfits) {
    final List<WardrobeItem> items = <WardrobeItem>[
      for (final Outfit o in outfits)
        for (final OutfitItem e in o.validItems)
          if (e.item != null) e.item!,
    ];
    if (items.isEmpty) return;
    PersonalizationService.instance.recordReject(
      items,
      ref.read(recommendationProvider.notifier).lastOccasion,
    );
  }

  /// 组合详情：底部弹层展示单品明细 + 推荐理由 + 语音播报。
  void _showOutfitDetail(BuildContext context, WidgetRef ref, Outfit outfit) {
    final ThemeData theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('搭配方案', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(outfit.reason, style: theme.textTheme.bodyMedium),
              if (outfit.voiceText.isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        outfit.voiceText,
                        style: theme.textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () {
                        // AI 以用户设定的称呼开场（默认『小主』）。
                        final UserProfile? profile =
                            ref.read(userProvider).value;
                        final String text = profile == null
                            ? outfit.voiceText
                            : profile.speakWithAppellation(outfit.voiceText);
                        ref.read(voiceProvider.notifier).speakAndUpdate(text);
                      },
                      icon: const Icon(Icons.volume_up_outlined, size: 18),
                      label: const Text('播报'),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              // 参数化试穿预览入口：人体轮廓 + 衣物贴图 + 身高滑块 + 衣长判断。
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(c).pop();
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => TryOnPreviewScreen(
                        items: outfit.validItems,
                        title: outfit.reason,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.accessibility_new_outlined, size: 18),
                label: const Text('试穿预览（可调身高）'),
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: <Widget>[
                    ...outfit.validItems
                        .map((OutfitItem e) => _outfitItemRow(theme, e)),
                    // 备选方案：由本地 LLM 输出（alternatives），无则不展示。
                    if (outfit.validAlternatives.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 8),
                      const Divider(height: 1),
                      const SizedBox(height: 8),
                      Text(
                        '备选方案',
                        style: theme.textTheme.titleSmall
                            ?.copyWith(color: theme.colorScheme.primary),
                      ),
                      const SizedBox(height: 4),
                      ...outfit.validAlternatives.map(
                        (OutfitAlternative alt) => _alternativeRow(theme, alt),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 备选方案行：单品名串联 + 替换理由。
  Widget _alternativeRow(ThemeData theme, OutfitAlternative alt) {
    final String names = alt.validItems
        .map((OutfitItem e) =>
            (e.item?.name.isNotEmpty ?? false) ? e.item!.name : categoryLabel(e.item!.category))
        .join(' + ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.swap_horiz_outlined, size: 16),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  names,
                  style: theme.textTheme.bodyMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (alt.reason.isNotEmpty)
                  Text(
                    alt.reason,
                    style: theme.textTheme.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _outfitItemRow(ThemeData theme, OutfitItem e) {
    final WardrobeItem it = e.item!;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: _thumb(it, 44, 88),
      title: Text(
        it.name.isEmpty ? categoryLabel(it.category) : it.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${categoryLabel(it.category)} · ${it.color.isNotEmpty ? it.color : '未填颜色'}'
        '${it.subcategory.isNotEmpty ? ' · ${subcategoryLabel(it.category, it.subcategory)}' : ''}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// 单品缩略图（缺失显示占位图标）。
  Widget _thumb(WardrobeItem it, double size, int cacheWidth) {
    final String? path = it.thumbPath.isNotEmpty
        ? it.thumbPath
        : (it.imagePath.isNotEmpty ? it.imagePath : null);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: size,
        height: size,
        child: path != null
            ? Image.file(
                File(path),
                fit: BoxFit.cover,
                cacheWidth: cacheWidth,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.checkroom_outlined),
              )
            : const Icon(Icons.checkroom_outlined),
      ),
    );
  }
}

// ==================== 推荐卡片 ====================

/// 单套推荐卡片：组合效果图（按策略 2D 贴图合成 / 平铺）+ 推荐理由。
class _OutfitCard extends StatelessWidget {
  final Outfit outfit;
  final VoidCallback onTap;
  final void Function(WardrobeItem item) onShowItem;
  final PreviewStrategy strategy;

  const _OutfitCard({
    required this.outfit,
    required this.onTap,
    required this.onShowItem,
    this.strategy = PreviewStrategy.composite2d,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // 大屏上卡片加宽，充分利用横向空间；手机保持 240dp。
    final double cardWidth =
        MediaQuery.sizeOf(context).width >= 600 ? 280 : 240;

    return SizedBox(
      width: cardWidth,
      child: Card(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // 组合效果图（按策略选择模板贴图 / 平铺 + 保存按钮 + 单品点击弹窗）。
                OutfitPreviewCard(
                  items: outfit.validItems,
                  height: 170,
                  showSaveButton: true,
                  showTryonButton: true,
                  strategy: strategy,
                  // 启用预置模特模板作为背景层，让组合图呈现「穿在模特上」效果。
                  showModelTemplate: true,
                  onItemTap: onShowItem,
                ),
                const SizedBox(height: 8),
                Text(
                  outfit.reason,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ==================== 首页动态标题 ====================

/// 首页动态标题：主行 日期 + 星期，副行 天气，星期下节假日。
///
/// 完全本地、零网络；天气由用户手动录入（[WeatherPrefs]），节假日来自
/// 内置 2026-2027 中国法定节假日（[CnHolidays]，可由 CDN 更新）。
class _HomeHeader extends StatelessWidget {
  const _HomeHeader();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DateTime now = DateTime.now();
    final String holiday = CnHolidays.nameOfToday() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: Text(
                CnHolidays.todayTitle(now),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            _HomeWeatherChip(theme: theme),
          ],
        ),
        if (holiday.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                holiday,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 天气 chip：展示手动天气；点击编辑并保存到 [WeatherPrefs]，保存后自动刷新。
class _HomeWeatherChip extends StatefulWidget {
  const _HomeWeatherChip({required this.theme});
  final ThemeData theme;

  @override
  State<_HomeWeatherChip> createState() => _HomeWeatherChipState();
}

class _HomeWeatherChipState extends State<_HomeWeatherChip> {
  String? _weather;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final String w = await WeatherPrefs.getWeather();
    if (mounted) setState(() => _weather = w);
  }

  Future<void> _edit() async {
    final String current = _weather ?? WeatherPrefs.kDefaultWeather;
    if (!mounted) return;
    final TextEditingController controller =
        TextEditingController(text: current);
    final String? result = await showDialog<String>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('今天天气'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '天气',
            hintText: '如「多云 26°C」「中雨 20°C 微风」',
            isDense: true,
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    await WeatherPrefs.setWeather(result);
    if (mounted) setState(() => _weather = result);
  }

  @override
  Widget build(BuildContext context) {
    final String weather = _weather ?? WeatherPrefs.kDefaultWeather;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: _edit,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Flexible(
            child: Text(
              weather,
              style: widget.theme.textTheme.bodyMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 2),
          Icon(Icons.edit_outlined,
              size: 14, color: widget.theme.colorScheme.outline),
        ],
      ),
    );
  }
}

// ==================== 档案摘要卡片 ====================

/// 用户档案摘要卡片：展示身高体重、肤色与风格/场合偏好，点击进入编辑。
class _ProfileSummaryCard extends StatelessWidget {
  final AsyncValue<UserProfile> profile;
  final VoidCallback onTap;

  const _ProfileSummaryCard({
    required this.profile,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Card(
      elevation: 1,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(Icons.person_outline, size: 20),
                  const SizedBox(width: 8),
                  const Text(
                    '我的档案',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  Text(
                    '点击编辑',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
              const SizedBox(height: 12),
              profile.when(
                loading: () => const LinearProgressIndicator(),
                error: (_, __) => const Text('档案加载失败'),
                data: (UserProfile p) => _buildContent(p, theme),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContent(UserProfile p, ThemeData theme) {
    final String sizeText = <String>[
      if (p.height != null) '身高 ${p.height!.toStringAsFixed(0)}cm',
      if (p.weight != null) '体重 ${p.weight!.toStringAsFixed(0)}kg',
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          sizeText.isEmpty ? '身高体重未填写' : sizeText,
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 4),
        Text(
          '肤色：${skinToneLabel(p.skinTone)}'
          '${p.hairStyle.isNotEmpty ? ' · 发型：${p.hairStyle}' : ''}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        if (p.stylePreferences.isNotEmpty) ...<Widget>[
          _chipRow(p.stylePreferences),
          const SizedBox(height: 6),
        ],
        if (p.occasions.isNotEmpty) _chipRow(p.occasions),
      ],
    );
  }

  /// 以只读 Chip 展示标签列表（风格 / 场合）。
  Widget _chipRow(List<String> items) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: items
          .map((String e) => Chip(
                label: Text(e, style: const TextStyle(fontSize: 12)),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ))
          .toList(),
    );
  }
}
