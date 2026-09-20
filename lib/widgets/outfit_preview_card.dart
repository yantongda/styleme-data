import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/responsive.dart';
import '../core/standard_library.dart';
import '../models/outfit.dart';
import '../models/wardrobe_item.dart';
import '../providers/recommendation_provider.dart';
import '../providers/user_provider.dart';
import '../services/beauty_recommender.dart';

/// 组合图模板槽位（相对坐标 0~1，供 [OutfitPreviewCard] 与位置指引页的
/// 编号圆点共用，保证叠加层精确对齐）。
class OutfitSlot {
  final String category;
  final double left;
  final double top;
  final double width;
  final double height;

  const OutfitSlot(
    this.category,
    this.left,
    this.top,
    this.width,
    this.height,
  );
}

/// 竖版模板槽位表：
/// - 上装：上部 40% 区域、宽 40%、水平居中；
/// - 外套：叠放于上装上方、宽 45%、透明度 0.9；
/// - 下装：中部 35% 区域、宽 35%、顶部与上装底部重叠 5%；
/// - 鞋子：底部 25% 区域、宽 25%、水平居中；
/// - 配饰：右上角、宽 15%。
const List<OutfitSlot> kOutfitSlots = <OutfitSlot>[
  OutfitSlot('top', 0.30, 0.00, 0.40, 0.40),
  OutfitSlot('outer', 0.275, 0.03, 0.45, 0.45),
  OutfitSlot('bottom', 0.325, 0.35, 0.35, 0.35),
  OutfitSlot('shoes', 0.375, 0.75, 0.25, 0.22),
  OutfitSlot('accessory', 0.83, 0.02, 0.15, 0.15),
];

/// 组合效果图（2D 贴图合成）。
///
/// 将一套搭配的单品按**竖版固定模板**拼接：
/// - 背景：浅灰渐变（#F5F5F5 → #E8E8E8），圆角 16dp；
/// - 上装：画布上部 40% 区域，宽 40%，水平居中；
/// - 下装：中部 35% 区域，宽 35%，水平居中，顶部与上装底部重叠 5%；
/// - 外套：叠放于上装上方，宽 45%，水平居中，透明度 0.9（可选）；
/// - 鞋子：底部 25% 区域，宽 25%，水平居中；
/// - 配饰：右上角，宽 15%（可选）。
///
/// 每个单品图片圆角 8dp + 轻阴影；`Image.file` 配 `cacheWidth` 防内存溢出；
/// 图片缺失显示占位图标。支持 [onItemTap] 单品点击回调（详情弹窗占位）。
///
/// [showSaveButton] 为 true 时提供「保存效果图」按钮：经 [RepaintBoundary]
/// 截取为 PNG 存入应用沙盒（后续可扩展写入系统相册）。
class OutfitPreviewCard extends StatefulWidget {
  /// 一套搭配的单品（含图片路径，缺失自动占位）。
  final List<OutfitItem> items;

  /// 画布高度（默认 180）。
  final double? height;

  /// 点击单品区域回调（占位接口，后续接入单品详情弹窗）。
  final void Function(WardrobeItem item)? onItemTap;

  /// 是否显示「保存为图片」按钮（右上角）。
  final bool showSaveButton;

  /// 渲染策略：默认 [PreviewStrategy.composite2d]（2D 贴图合成）。
  /// [PreviewStrategy.tiled] 走轻量平铺（无阴影/透明/重叠），供低端设备降级。
  /// [PreviewStrategy.ai] 当前无模型，与 composite2d 行为一致（回退 2D）。
  final PreviewStrategy strategy;

  /// 是否叠加**预置模特模板**作为背景层（[StandardLibrary.modelTemplateBundlePath]）。
  ///
  /// 推荐效果展示场景启用（如首页推荐卡、试衣镜页），用于让组合效果图
  /// 呈现「穿在模特上」的真实感。空态/低端渲染时关闭（默认 false），
  /// 避免对既有性能与测试造成影响。
  final bool showModelTemplate;

  /// 模特模板的不透明度（0~1），仅在 [showModelTemplate] 为 true 时生效。
  final double modelTemplateOpacity;

  /// 是否显示「试穿预览」按钮（右下角）：点击携带本卡片的单品进入
  /// 参数化试穿预览页（/fit-preview）。
  final bool showTryonButton;

  /// 是否显示「美妆灵感」按钮（左下角）：按档案肤色 + 场合 + 本套服装
  /// 主色给出唇/颊/眼推荐（内置离线知识库）。
  final bool showBeautyButton;

  const OutfitPreviewCard({
    super.key,
    required this.items,
    this.height,
    this.onItemTap,
    this.showSaveButton = false,
    this.strategy = PreviewStrategy.composite2d,
    this.showModelTemplate = false,
    this.modelTemplateOpacity = 0.35,
    this.showTryonButton = false,
    this.showBeautyButton = false,
  });

  @override
  State<OutfitPreviewCard> createState() => _OutfitPreviewCardState();
}

class _OutfitPreviewCardState extends State<OutfitPreviewCard> {
  final GlobalKey _boundaryKey = GlobalKey();
  bool _saving = false;

  WardrobeItem? _first(String category) {
    for (final OutfitItem e in widget.items) {
      final WardrobeItem? it = e.item;
      if (it != null && it.category == category) return it;
    }
    return null;
  }

  /// 卡片内可解析的单品列表（OutfitItem.item 非空者）。
  List<WardrobeItem> _resolvableItems() => widget.items
      .where((OutfitItem e) => e.item != null)
      .map((OutfitItem e) => e.item!)
      .toList();

  /// 进入参数化试穿预览（携带本卡片全部单品）。
  void _openFitPreview() {
    final List<WardrobeItem> items = _resolvableItems();
    if (items.isEmpty) return;
    context.push('/fit-preview', extra: items);
  }

  // -------------------- 美妆灵感 --------------------

  /// 打开美妆推荐弹层：按档案肤色 + 当前场合 + 本套服装主色，
  /// 从内置离线知识库给出唇/颊/眼推荐（撞色自动规避）。
  Future<void> _showBeautySheet() async {
    final List<WardrobeItem> items = _resolvableItems();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext sheetContext) => Consumer(
        builder: (BuildContext ctx, WidgetRef ref, _) {
          final BeautyRecommender recommender = BeautyRecommender.instance;
          return FutureBuilder<BeautyAdvice>(
            future: () async {
              await recommender.ensureLoaded();
              return recommender.recommend(
                skinTone: ref.read(userProvider).value?.skinTone ?? 'neutral',
                occasion: ref.read(recommendationProvider.notifier).lastOccasion,
                outfitHexes: <String>[
                  for (final WardrobeItem it in items)
                    if (it.colorHex.isNotEmpty) it.colorHex,
                ],
              );
            }(),
            builder: (BuildContext c, AsyncSnapshot<BeautyAdvice> snap) {
              final Widget body;
              if (!snap.hasData) {
                body = const Center(child: CircularProgressIndicator());
              } else if (snap.data!.isEmpty) {
                body = const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('暂无推荐，先去录入带颜色的单品吧'),
                );
              } else {
                body = _BeautyAdviceList(advice: snap.data!);
              }
              return SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('美妆灵感', style: Theme.of(c).textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        '按你的肤色、场合与这套搭配的颜色生成（离线推荐）',
                        style: Theme.of(c).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Flexible(child: SingleChildScrollView(child: body)),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  // -------------------- 保存为 PNG --------------------

  /// 截取 [RepaintBoundary] 为 PNG 并保存到沙盒 outfit_previews/ 目录。
  Future<void> _savePng() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final RenderRepaintBoundary boundary =
          _boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final ui.Image image = await boundary.toImage(pixelRatio: 2.0);
      try {
        final ByteData? byteData =
            await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData == null) throw StateError('截图数据为空');
        final Directory base = await getApplicationDocumentsDirectory();
        final Directory dir = Directory(p.join(base.path, 'outfit_previews'));
        if (!await dir.exists()) await dir.create(recursive: true);
        final File file = File(p.join(
          dir.path,
          'outfit_${DateTime.now().millisecondsSinceEpoch}.png',
        ));
        await file.writeAsBytes(byteData.buffer.asUint8List());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('组合效果图已保存到本地')),
          );
        }
      } finally {
        image.dispose();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('保存失败，请重试')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final WardrobeItem? top = _first('top');
    final WardrobeItem? bottom = _first('bottom');
    final WardrobeItem? shoes = _first('shoes');

    return SizedBox(
      height: widget.height ?? 180,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: RepaintBoundary(
              key: _boundaryKey,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[Color(0xFFF5F5F5), Color(0xFFE8E8E8)],
                    ),
                  ),
                  child: LayoutBuilder(
                    builder: (BuildContext context, BoxConstraints c) {
                      // 低端设备平铺模板：轻量、无重叠/阴影，重绘开销最低。
                      if (widget.strategy == PreviewStrategy.tiled) {
                        // 平铺策略下也允许叠加模特模板（保持视觉一致）。
                        if (widget.showModelTemplate) {
                          return Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              _buildModelTemplateLayer(),
                              _buildTiled(widget.items, widget.onItemTap, c),
                            ],
                          );
                        }
                        return _buildTiled(widget.items, widget.onItemTap, c);
                      }
                      // 其余（high/medium 及 AI 回退）走 2D 贴图合成模板。
                      final double w = c.maxWidth;
                      final double h = c.maxHeight;
                      return Stack(
                        children: <Widget>[
                          if (widget.showModelTemplate) _buildModelTemplateLayer(),
                          // 按模板槽位摆放各品类单品（坐标与 kOutfitSlots 一致）。
                          for (final OutfitSlot slot in kOutfitSlots)
                            if (_first(slot.category) != null)
                              Positioned(
                                left: w * slot.left,
                                top: h * slot.top,
                                width: w * slot.width,
                                height: h * slot.height,
                                child: slot.category == 'outer'
                                    ? Opacity(
                                        opacity: 0.9,
                                        child: _ItemTile(
                                          item: _first(slot.category)!,
                                          onTap: widget.onItemTap,
                                        ),
                                      )
                                    : _ItemTile(
                                        item: _first(slot.category)!,
                                        onTap: widget.onItemTap,
                                      ),
                              ),
                          // 空态：无核心单品时显示居中占位。
                          if (top == null && bottom == null && shoes == null)
                            const Center(
                              child: Icon(
                                Icons.checkroom_outlined,
                                size: 36,
                                color: Colors.black26,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          // 保存按钮（位于截图区域之外，避免进入 PNG）。
          if (widget.showSaveButton)
            Positioned(
              top: 6,
              right: 6,
              child: _saving
                  ? const SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : IconButton.filledTonal(
                      icon: const Icon(Icons.download_outlined, size: 18),
                      tooltip: '保存效果图',
                      visualDensity: VisualDensity.compact,
                      onPressed: _savePng,
                    ),
            ),
          // 试穿预览按钮（位于截图区域之外，避免进入 PNG）。
          if (widget.showTryonButton && _resolvableItems().isNotEmpty)
            Positioned(
              bottom: 6,
              right: 6,
              child: IconButton.filledTonal(
                icon: const Icon(Icons.accessibility_new, size: 18),
                tooltip: '试穿预览',
                visualDensity: VisualDensity.compact,
                onPressed: _openFitPreview,
              ),
            ),
          // 美妆灵感按钮（左下角，与试穿预览对称）。
          if (widget.showBeautyButton && _resolvableItems().isNotEmpty)
            Positioned(
              bottom: 6,
              left: 6,
              child: IconButton.filledTonal(
                icon: const Icon(Icons.face_retouching_natural, size: 18),
                tooltip: '美妆灵感',
                visualDensity: VisualDensity.compact,
                onPressed: _showBeautySheet,
              ),
            ),
        ],
      ),
    );
  }
}

  /// 平铺拼接布局（轻量降级）：将单品缩略图按每行至多 3 个平铺，
  /// 无重叠、无阴影、无透明度混合，重绘与合成开销最低，专供低端设备。
  Widget _buildTiled(
    List<OutfitItem> items,
    void Function(WardrobeItem item)? onItemTap,
    BoxConstraints c,
  ) {
    final double w = c.maxWidth;
    final List<WardrobeItem> resolved = items
        .where((OutfitItem e) => e.item != null)
        .map((OutfitItem e) => e.item!)
        .toList();
    if (resolved.isEmpty) {
      return const Center(
        child: Icon(
          Icons.checkroom_outlined,
          size: 36,
          color: Colors.black26,
        ),
      );
    }
    final double tile = (w - 32) / 3; // 左右各 12 内边距，行内 3 个
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: resolved
            .map(
              (WardrobeItem it) => SizedBox(
                width: tile,
                height: tile,
                child: _ItemTile(item: it, onTap: onItemTap),
              ),
            )
            .toList(),
      ),
    );
  }

/// 美妆推荐列表（唇/颊/眼三节，每节首选大卡 + 次选小行）。
class _BeautyAdviceList extends StatelessWidget {
  final BeautyAdvice advice;

  const _BeautyAdviceList({required this.advice});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<Widget> sections = <Widget>[];
    for (final MakeupKind kind in MakeupKind.values) {
      final List<MakeupRecommendation> list = advice.of(kind);
      if (list.isEmpty) continue;
      sections.add(
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: Row(
            children: <Widget>[
              Icon(_kindIcon(kind), size: 16, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
              Text(
                kind.label,
                style: theme.textTheme.titleSmall,
              ),
            ],
          ),
        ),
      );
      // 首选（大卡）。
      final MakeupRecommendation top = list.first;
      sections.add(
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: <Widget>[
              _swatch(theme, top.entry.hex, size: 34),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${top.entry.label} · 首选',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      top.reason,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
      // 次选（小行）。
      for (int i = 1; i < list.length; i++) {
        final MakeupRecommendation r = list[i];
        sections.add(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: <Widget>[
                _swatch(theme, r.entry.hex, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${r.entry.label}：${r.reason}',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: sections,
    );
  }

  IconData _kindIcon(MakeupKind kind) => switch (kind) {
        MakeupKind.lip => Icons.favorite_border,
        MakeupKind.blush => Icons.blur_on,
        MakeupKind.eye => Icons.remove_red_eye_outlined,
      };

  Widget _swatch(ThemeData theme, String hex, {double size = 24}) {
    final Color c = _hexToColor(hex);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c,
        shape: BoxShape.circle,
        // 主题化描边（替代硬编码 black26）：仅用于浅色色板的边界辨识。
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
    );
  }

  Color _hexToColor(String hex) {
    final String cleaned = hex.replaceFirst('#', '');
    final int? value = int.tryParse(cleaned, radix: 16);
    if (value == null) return Colors.grey;
    return Color(0xFF000000 | value);
  }
}

/// 预置模特模板背景层（叠加在渐变之上、单品贴图之下）。
///
/// 使用 [StandardLibrary.modelTemplateBundlePath]（透明底剪影 PNG），
/// `ObjectFit.contain` 居中显示，按 [OutfitPreviewCard.modelTemplateOpacity]
/// 调透明度。资源加载失败时直接返回 SizedBox.shrink，不影响主图层。
Widget _buildModelTemplateLayer() {
  return Positioned.fill(
    child: IgnorePointer(
      child: Opacity(
        opacity: 0.35,
        child: Image.asset(
          StandardLibrary.modelTemplateBundlePath,
          fit: BoxFit.contain,
          alignment: Alignment.center,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
    ),
  );
}

/// 单个单品贴片：圆角 8 + 轻阴影 + Image.file（cacheWidth 降采样）。
class _ItemTile extends StatelessWidget {
  final WardrobeItem item;
  final void Function(WardrobeItem item)? onTap;

  const _ItemTile({required this.item, this.onTap});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? path = item.thumbPath.isNotEmpty
        ? item.thumbPath
        : (item.imagePath.isNotEmpty ? item.imagePath : null);

    // 阴影容器（外扩 2dp 防裁剪）——极简减淡：贴片在渐变背景上
    // 保留最低分离度，不再叠加明显投影。
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 3,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Material(
          color: theme.colorScheme.surfaceContainerHighest,
          child: InkWell(
            onTap: onTap == null ? null : () => onTap!(item),
            child: SizedBox.expand(
              child: path != null
                  ? Image.file(
                      File(path),
                      fit: BoxFit.cover,
                      cacheWidth: 120,
                      errorBuilder: (_, __, ___) => _placeholder(theme),
                    )
                  : _placeholder(theme),
            ),
          ),
        ),
      ),
    );
  }

  Widget _placeholder(ThemeData theme) {
    return Container(
      color: theme.colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.checkroom_outlined, size: 18)),
    );
  }
}
