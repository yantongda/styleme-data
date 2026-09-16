import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/responsive.dart';
import '../core/standard_library.dart';
import '../models/outfit.dart';
import '../models/wardrobe_item.dart';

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

    // 阴影容器（外扩 2dp 防裁剪）。
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 4,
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
