import 'dart:io';

import 'package:flutter/material.dart';

import '../core/body_metrics.dart';
import '../core/constants.dart';
import '../core/garment_fit.dart';
import '../models/outfit.dart';
import '../models/user_profile.dart';
import '../models/wardrobe_item.dart';
import 'body_silhouette_painter.dart';

/// 标准化衣物图在画布中的**主体覆盖率**。
///
/// `ImageProcessor.normalizeClothing` 把主体长边缩放到
/// [kNormalizedTargetLongEdge]（200px）后居中放进 300×300 的透明画布，
/// 因此图片里主体只占画布的 `200/300`。用 `BoxFit.fill` 铺到衣物实际
/// 占位矩形时，主体会被缩到真实尺寸的 2/3，故需按此系数**反向放大**矩形。
const double kNormalizedCoverage = 200 / 300;

/// 归一化覆盖率补偿系数（矩形放大倍数）。
const double kCoverageCompensation = 1 / kNormalizedCoverage;

/// 单件衣物在试穿画布上的摆放结果。
///
/// 为什么 [rect] 与 [subjectRect] 要分开：
/// 标准化衣物图（`ImageProcessor.normalizeClothing`）把主体长边缩到 200px
/// 后**居中**放进 300×300 的透明画布，主体只占画布的 2/3，四周是透明填充。
/// 因此贴图矩形 [rect] 必须比衣物真实轮廓大（否则主体会被缩到 2/3），
/// 而 [subjectRect] 才是衣物主体实际呈现的位置与大小。
///
/// 贴图统一用 [BoxFit.contain]：主体在画布中保持原宽高比，不会被拉变形。
class GarmentPlacement {
  /// 衣物分类码。
  final String category;

  /// 单品。
  final WardrobeItem item;

  /// **贴图矩形**（画布像素）：正方形，边长 = 主体长边 × [kCoverageCompensation]。
  final Rect rect;

  /// **主体矩形**（画布像素）：衣物在身体上实际呈现的位置与大小。
  final Rect subjectRect;

  /// 衣长判断。
  final GarmentFitResult fit;

  /// 贴图适配方式（统一 contain）。
  final BoxFit boxFit;

  const GarmentPlacement({
    required this.category,
    required this.item,
    required this.rect,
    required this.subjectRect,
    required this.fit,
    this.boxFit = BoxFit.contain,
  });
}

/// 依据人体几何计算单件衣物的摆放矩形与衣长判断（**纯函数，可单测**）。
///
/// - 上装 / 外套：顶边对齐 **HPS（高肩点）**，高度 = 衣长，宽度 = 衣宽；
/// - 下装：顶边对齐**腰围线**；
/// - 鞋：两只并排，底边贴地；
/// - 配饰：按子分类映射到头 / 颈 / 胸 / 腰 / 髋侧。
GarmentPlacement placeGarment(
  WardrobeItem item,
  BodyGeometry g, {
  double? heightCm,
}) {
  final double h = heightCm ?? g.metrics.heightCm;
  final BodyMetrics m = g.metrics;
  final GarmentSpec spec = garmentSpecFor(item.category, item.subcategory);
  final GarmentFitResult fit = evaluateGarmentFit(
    category: item.category,
    subcategory: item.subcategory,
    heightCm: h,
  );

  switch (item.category) {
    case 'top':
    case 'outer':
      // 顶边对齐 HPS（高肩点，服装长度的起量点）。
      return _contain(
        item: item,
        fit: fit,
        g: g,
        subjectWidthCm: spec.widthCm,
        subjectHeightCm: spec.lengthCm,
        centerX: g.centerX,
        topCm: m.hps,
      );

    case 'bottom':
      // 顶边对齐腰围线（裤腰 / 裙腰）。
      return _contain(
        item: item,
        fit: fit,
        g: g,
        subjectWidthCm: spec.widthCm,
        subjectHeightCm: spec.lengthCm,
        centerX: g.centerX,
        topCm: m.waist,
      );

    case 'shoes':
      // 单只鞋：底边贴地；鞋长（[spec.lengthCm]）沿水平方向呈现，
      // 高度取鞋帮高（[spec.widthCm]）。两只并排于双腿下方。
      return _contain(
        item: item,
        fit: fit,
        g: g,
        subjectWidthCm: spec.lengthCm * 0.55,
        subjectHeightCm: spec.widthCm * 1.15,
        centerX: g.xAt(-m.hipWidth * 0.48),
        bottomCm: 0,
      );

    case 'accessory':
      return _accessoryRect(item, g);

    default:
      // 未知分类：兜底按上装处理。
      return _contain(
        item: item,
        fit: fit,
        g: g,
        subjectWidthCm: spec.widthCm,
        subjectHeightCm: spec.lengthCm,
        centerX: g.centerX,
        topCm: m.hps,
      );
  }
}

/// 构造「正方形贴图矩形 + 真实主体矩形」的摆放结果。
///
/// [topCm] 与 [bottomCm] 二选一：给出主体顶边 / 底边的离地高度（cm）。
/// 主体在归一化图中居中，故主体中心 = 贴图矩形中心。
GarmentPlacement _contain({
  required WardrobeItem item,
  required GarmentFitResult fit,
  required BodyGeometry g,
  required double subjectWidthCm,
  required double subjectHeightCm,
  required double centerX,
  double? topCm,
  double? bottomCm,
}) {
  final double ppc = g.pixelsPerCm;
  final double subjectW = subjectWidthCm * ppc;
  final double subjectH = subjectHeightCm * ppc;

  // 主体中心离地高度：顶边已知时直接用顶边；底边已知时补上主体高度。
  final double subjectTopCm =
      topCm ?? ((bottomCm ?? 0) + subjectHeightCm);
  // 画布 Y 向下增长：顶边 Y + 半个主体高 = 主体中心 Y。
  final double cy = g.yAt(subjectTopCm) + subjectH / 2;

  // 贴图矩形：正方形，边长 = 主体长边 × 补偿系数（主体只占归一化图的 2/3）。
  final double longEdgeCm =
      subjectWidthCm > subjectHeightCm ? subjectWidthCm : subjectHeightCm;
  final double side = longEdgeCm * ppc * kCoverageCompensation;

  return GarmentPlacement(
    category: item.category,
    item: item,
    rect: Rect.fromCenter(
      center: Offset(centerX, cy),
      width: side,
      height: side,
    ),
    subjectRect: Rect.fromCenter(
      center: Offset(centerX, cy),
      width: subjectW,
      height: subjectH,
    ),
    fit: fit,
  );
}

/// 配饰摆放：按子分类映射到身体对应位置（方形矩形，避免贴图变形）。
GarmentPlacement _accessoryRect(WardrobeItem item, BodyGeometry g) {
  final BodyMetrics m = g.metrics;
  final double size = 0.11 * m.heightCm;
  final double px = g.len(size);

  double cx = g.centerX;
  double cy;
  switch (item.subcategory) {
    case 'hat':
      cy = g.headTopY + px * 0.18;
      break;
    case 'glasses':
      cy = g.headCenterY;
      break;
    case 'scarf':
      cy = (g.chinY + g.shoulderY) / 2;
      break;
    case 'jewelry':
      cy = g.yAt(m.bust);
      break;
    case 'belt':
      cy = g.yAt(m.waist);
      break;
    case 'bag':
      cx = g.xAt(m.hipWidth * 0.62);
      cy = g.yAt(m.hip);
      break;
    default:
      cy = g.yAt(m.bust);
  }
  // 配饰的贴图矩形与主体矩形都取正方形：源图本身是正方形透明画布，
  // 主体在其中居中，等比 contain 即可，无需覆盖率补偿。
  final Rect square = Rect.fromCenter(
    center: Offset(cx, cy),
    width: px,
    height: px,
  );
  return GarmentPlacement(
    category: item.category,
    item: item,
    rect: square,
    subjectRect: square,
    fit: evaluateGarmentFit(
      category: item.category,
      subcategory: item.subcategory,
      heightCm: m.heightCm,
    ),
  );
}

/// 参数化试穿预览。
///
/// 组成：
/// 1. **CustomPaint 人体轮廓**（[BodySilhouettePainter]），随身高实时重绘；
/// 2. **标准化衣物贴图**：按 [placeGarment] 的摆放矩形叠到身体对应位置；
/// 3. **底部身高滑块**：150~190cm，拖动即更新轮廓、贴图位置与衣长判断；
/// 4. **衣长判断标签**：每单品一枚「偏短 / 合适 / 偏长」徽标 + 顶部总评。
///
/// 全部为本地绘制与本地图片，零网络。
class ParametricTryOnPreview extends StatefulWidget {
  /// 参与试穿的单品。
  final List<OutfitItem> items;

  /// 用户档案（提供肩宽 / 三围，缺失按典型比例回退）。
  final UserProfile? profile;

  /// 初始身高（cm）；未给时取档案身高，再缺省 165。
  final double? initialHeightCm;

  /// 身高变化回调（供外部持久化 / 联动）。
  final ValueChanged<double>? onHeightChanged;

  /// 是否显示底部身高滑块。
  final bool showSlider;

  /// 是否显示衣长判断标签。
  final bool showFitLabels;

  /// 是否显示辅助线（调试用）。
  final bool showGuides;

  /// 画布高度；为空时随父容器撑满（Expanded）。
  final double? height;

  const ParametricTryOnPreview({
    super.key,
    required this.items,
    this.profile,
    this.initialHeightCm,
    this.onHeightChanged,
    this.showSlider = true,
    this.showFitLabels = true,
    this.showGuides = false,
    this.height,
  });

  @override
  State<ParametricTryOnPreview> createState() => _ParametricTryOnPreviewState();
}

class _ParametricTryOnPreviewState extends State<ParametricTryOnPreview> {
  late double _heightCm;

  @override
  void initState() {
    super.initState();
    _heightCm = clampHeight(
      widget.initialHeightCm ??
          widget.profile?.height ??
          BodyMetrics.kDefaultHeightCm,
    );
  }

  @override
  void didUpdateWidget(covariant ParametricTryOnPreview old) {
    super.didUpdateWidget(old);
    if (old.initialHeightCm != widget.initialHeightCm &&
        widget.initialHeightCm != null) {
      _heightCm = clampHeight(widget.initialHeightCm!);
    }
  }

  /// 当前人体参数（按滑块身高 + 档案围度）。
  BodyMetrics get _metrics => widget.profile == null
      ? BodyMetrics.typical(_heightCm)
      : BodyMetrics.fromProfile(widget.profile!, heightCm: _heightCm);

  /// 参与试穿且能解析出单品的条目。
  List<WardrobeItem> get _resolved => widget.items
      .where((OutfitItem e) => e.item != null)
      .map((OutfitItem e) => e.item!)
      .toList();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<WardrobeItem> resolved = _resolved;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 顶部总评（仅当有可判断单品时）。
        if (widget.showFitLabels && resolved.isNotEmpty)
          _OverallFitBar(
            items: resolved,
            heightCm: _heightCm,
          ),
        // 画布。
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: _buildCanvas(resolved),
          ),
        ),
        // 底部滑块。
        if (widget.showSlider)
          _HeightSlider(
            heightCm: _heightCm,
            onChanged: (double v) {
              setState(() => _heightCm = v);
              widget.onHeightChanged?.call(v);
            },
          ),
        if (widget.showFitLabels && resolved.isNotEmpty)
          _FitChips(items: resolved, heightCm: _heightCm),
        const SizedBox(height: 4),
        // 说明（帮助理解滑块作用）。
        if (widget.showSlider)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              '拖动滑块改变身高，衣长判断会随身体比例变化（衣物尺寸按常规成衣估算）',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
      ],
    );
  }

  Widget _buildCanvas(List<WardrobeItem> resolved) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final Size size = Size(c.maxWidth, c.maxHeight);
        final BodyGeometry g = BodyGeometry.fit(_metrics, size);
        return ClipRect(
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: CustomPaint(
                  painter: BodySilhouettePainter(
                    geometry: g,
                    style: BodySilhouetteStyle(showGuides: widget.showGuides),
                  ),
                ),
              ),
              // 衣物贴图（顺序：下装 → 上装 → 外套 → 鞋 → 配饰，保证遮挡关系）。
              for (final WardrobeItem it in _sorted(resolved))
                _buildGarment(it, g),
            ],
          ),
        );
      },
    );
  }

  /// 叠放顺序：下装在最底层，配饰在最上层。
  List<WardrobeItem> _sorted(List<WardrobeItem> items) {
    const List<String> order = <String>[
      'bottom',
      'top',
      'outer',
      'shoes',
      'accessory',
    ];
    final List<WardrobeItem> list = List<WardrobeItem>.of(items);
    list.sort((WardrobeItem a, WardrobeItem b) {
      final int ia = order.indexOf(a.category);
      final int ib = order.indexOf(b.category);
      return (ia < 0 ? 99 : ia).compareTo(ib < 0 ? 99 : ib);
    });
    return list;
  }

  Widget _buildGarment(WardrobeItem item, BodyGeometry g) {
    final GarmentPlacement p = placeGarment(item, g);
    final String? path = item.thumbPath.isNotEmpty
        ? item.thumbPath
        : (item.imagePath.isNotEmpty ? item.imagePath : null);

    return Positioned.fromRect(
      rect: p.rect,
      child: IgnorePointer(
        child: path != null
            ? Image.file(
                File(path),
                fit: p.boxFit,
                // 试穿预览贴图尺寸有限，降采样避免占用过多内存。
                cacheWidth: 200,
                errorBuilder: (_, __, ___) => _GarmentPlaceholder(
                  label: subcategoryLabel(item.category, item.subcategory),
                ),
              )
            : _GarmentPlaceholder(
                label: subcategoryLabel(item.category, item.subcategory),
              ),
      ),
    );
  }
}

/// 衣物占位（无图片时）：半透明色块 + 品类文字。
class _GarmentPlaceholder extends StatelessWidget {
  final String label;

  const _GarmentPlaceholder({required this.label});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.35),
        ),
      ),
      alignment: Alignment.center,
      child: FittedBox(
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Text(
            label.isEmpty ? '单品' : label,
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onPrimaryContainer),
          ),
        ),
      ),
    );
  }
}

/// 顶部总评条：整体衣长评价 + 当前身高。
class _OverallFitBar extends StatelessWidget {
  final List<WardrobeItem> items;
  final double heightCm;

  const _OverallFitBar({required this.items, required this.heightCm});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<GarmentFitResult> results = items
        .map((WardrobeItem it) => evaluateGarmentFit(
              category: it.category,
              subcategory: it.subcategory,
              heightCm: heightCm,
            ))
        .toList();
    final GarmentFitStatus status = overallFitStatus(results);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
      child: Row(
        children: <Widget>[
          Icon(Icons.straighten_outlined,
              size: 16, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Text(
            '整体衣长',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Color(_barColor(status)).withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _statusLabel(status),
              style: theme.textTheme.labelMedium?.copyWith(
                color: Color(_barColor(status)),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const Spacer(),
          Text(
            '${heightCm.toStringAsFixed(0)}cm',
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  /// 总评色：无可判断单品时按「合适」显示，避免出现无意义的灰色徽标。
  int _barColor(GarmentFitStatus s) => garmentFitColorValue(
        s == GarmentFitStatus.notApplicable ? GarmentFitStatus.fit : s,
      );

  String _statusLabel(GarmentFitStatus s) {
    switch (s) {
      case GarmentFitStatus.tooShort:
        return '偏短';
      case GarmentFitStatus.fit:
        return '合适';
      case GarmentFitStatus.tooLong:
        return '偏长';
      case GarmentFitStatus.notApplicable:
        return '合适';
    }
  }
}

/// 底部身高滑块（150~190cm）。
class _HeightSlider extends StatelessWidget {
  final double heightCm;
  final ValueChanged<double> onChanged;

  const _HeightSlider({required this.heightCm, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 16, 0),
      child: Row(
        children: <Widget>[
          const SizedBox(width: 8, child: Icon(Icons.height_outlined, size: 18)),
          Expanded(
            child: Slider(
              value: heightCm,
              min: BodyMetrics.kMinHeightCm,
              max: BodyMetrics.kMaxHeightCm,
              divisions:
                  (BodyMetrics.kMaxHeightCm - BodyMetrics.kMinHeightCm).toInt(),
              label: '${heightCm.toStringAsFixed(0)}cm',
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 52,
            child: Text(
              '${heightCm.toStringAsFixed(0)}cm',
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单品衣长徽标行。
class _FitChips extends StatelessWidget {
  final List<WardrobeItem> items;
  final double heightCm;

  const _FitChips({required this.items, required this.heightCm});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<GarmentFitResult> results = items
        .map((WardrobeItem it) => evaluateGarmentFit(
              category: it.category,
              subcategory: it.subcategory,
              heightCm: heightCm,
            ))
        .toList();

    return SizedBox(
      height: 32,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final WardrobeItem it = items[i];
          final GarmentFitResult r = results[i];
          final String name = subcategoryLabel(it.category, it.subcategory);
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Color(r.colorValue).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Color(r.colorValue).withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  name.isEmpty ? categoryLabel(it.category) : name,
                  style: theme.textTheme.labelSmall,
                ),
                const SizedBox(width: 6),
                Text(
                  r.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: Color(r.colorValue),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
