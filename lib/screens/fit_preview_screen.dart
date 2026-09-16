import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/body_metrics.dart';
import '../core/constants.dart';
import '../models/item_measurements.dart';
import '../models/user_profile.dart';
import '../models/wardrobe_item.dart';
import '../providers/user_provider.dart';
import '../services/fit_calculator.dart';
import '../widgets/body_model_canvas.dart';

/// 参数化试穿预览页。
///
/// 布局（产品规格）：
/// - 顶部：返回 + 标题；
/// - 中间：试穿效果图（占屏约 70%，参数化人体 + 衣物贴图）；
/// - 单品结论行：每件**可判断**单品（上装 / 外套 / 连衣裙 / 裤装）的
///   「偏短 / 合适 / 偏长（拖地）」彩色徽标；鞋与配饰只贴图、不参与判断；
/// - 底部：身高滑块（150 ~ 190cm）+ 整体结论 + 对比模式开关。
///
/// 对比模式：并排展示 155 / 165 / 175 三个身高的人体与衣长结论，
/// 直观呈现「同一套衣服在不同身高下的差异」。
///
/// 全部数据来源本地：身材取自 userProvider（档案），衣物尺寸取自
/// wardrobe_items.measurements（未录入用品类默认值），贴图优先标准化白底图。
/// 拖动滑块实时重算落位与判断，纯本地计算、零网络。
class FitPreviewScreen extends ConsumerStatefulWidget {
  /// 一套搭配的单品（组合效果图卡片「试穿预览」按钮传入）。
  final List<WardrobeItem> items;

  const FitPreviewScreen({super.key, required this.items});

  @override
  ConsumerState<FitPreviewScreen> createState() => _FitPreviewScreenState();
}

class _FitPreviewScreenState extends ConsumerState<FitPreviewScreen> {
  /// 当前身高（cm）。
  double _height = 165;

  /// 是否为三身高对比模式。
  bool _compare = false;

  /// 对比模式的三个身高（cm）。
  static const List<double> kCompareHeights = <double>[155, 165, 175];

  @override
  void initState() {
    super.initState();
    // 初始身高取档案值（滑块范围内）。
    final UserProfile? profile = ref.read(userProvider).value;
    _height = clampPreviewHeight(profile?.height ?? 165);
  }

  // -------------------- 数据组装 --------------------

  /// 按「下装 → 连衣裙/上装 → 外套 → 鞋 → 配饰」排序（贴图叠放顺序）。
  List<WardrobeItem> get _orderedItems {
    int priority(WardrobeItem it) {
      final FitGarmentType? t =
          fitGarmentTypeFor(it.category, it.subcategory);
      if (t == FitGarmentType.pant) return 0;
      if (t == FitGarmentType.dress) return 1;
      if (it.category == 'outer') return 3;
      if (t == FitGarmentType.top) return 2;
      if (it.category == 'shoes') return 4; // 鞋叠在衣物之上。
      if (it.category == 'accessory') return 5; // 配饰最上层（围巾/腰带需盖住衣服）。
      return 6; // 未知分类兜底。
    }

    final List<WardrobeItem> list = <WardrobeItem>[...widget.items];
    list.sort((WardrobeItem a, WardrobeItem b) =>
        priority(a).compareTo(priority(b)));
    return list;
  }

  /// 生成给定身高下的衣物图层（躯干类 + 鞋 + 配饰）。
  ///
  /// 躯干类（上装 / 外套 / 连衣裙 / 裤装）需要有效长度参与衣长落位；鞋与配饰
  /// **不参与衣长判断**，但其贴图位置由 [garmentRectsFor] 按人体关键点计算，
  /// 因此同样入列——此前被 `type == null` 直接跳过，导致一套搭配里的鞋与配饰
  /// 在试穿图上完全不可见。
  List<GarmentLayer> _buildLayers(double heightCm) {
    final List<GarmentLayer> layers = <GarmentLayer>[];
    for (final WardrobeItem it in _orderedItems) {
      final FitGarmentType? type =
          fitGarmentTypeFor(it.category, it.subcategory);
      final double length = effectiveLengthFor(
            category: it.category,
            subcategory: it.subcategory,
            measurements: it.measurements,
          ) ??
          0;
      // 躯干类必须有有效长度才能落位；鞋 / 配饰不依赖长度。
      if (type != null && length <= 0) continue;
      final (String?, bool) image = _displayImage(it);
      layers.add(
        GarmentLayer(
          type: type ?? FitGarmentType.top,
          lengthCm: length,
          widthCm: defaultGarmentWidth(
            category: it.category,
            subcategory: it.subcategory,
          ),
          category: it.category,
          subcategory: subcategoryLabel(it.category, it.subcategory),
          imagePath: image.$1,
          isNormalized: image.$2,
          fallbackColor: _fallbackColorOf(it),
        ),
      );
    }
    return layers;
  }

  /// 单项试穿结论（含尺寸与衣摆比例），供结论行展示。
  List<GarmentFit> _computeFits(double heightCm) {
    final List<GarmentFit> fits = <GarmentFit>[];
    for (final WardrobeItem it in widget.items) {
      if (fitGarmentTypeFor(it.category, it.subcategory) == null) continue;
      fits.add(
        GarmentFit.compute(
          category: it.category,
          subcategory: it.subcategory,
          heightCm: heightCm,
          measurements: it.measurements,
        ),
      );
    }
    return fits;
  }

  /// 贴图来源 + 是否为归一化图：标准化白底图优先，回退缩略图 / 原图。
  ///
  /// 返回值第二项为 `true` 表示该图是 [normalizeClothing] 的产物（带透明留边，
  /// 主体只占画布 2/3），画布需按 `kCoverageCompensation` 放大贴图矩形；
  /// 原始照片必须为 `false`，否则会被错误放大 1.5 倍。
  (String?, bool) _displayImage(WardrobeItem it) {
    if (it.standardizedImagePath.isNotEmpty) {
      return (it.standardizedImagePath, true);
    }
    if (it.thumbPath.isNotEmpty) return (it.thumbPath, false);
    if (it.imagePath.isNotEmpty) return (it.imagePath, false);
    return (null, false);
  }

  /// 无图兜底色块：用衣物主色（colorHex），解析失败用默认紫灰。
  Color _fallbackColorOf(WardrobeItem it) {
    final String hex = it.colorHex;
    if (hex.length >= 7 && hex.startsWith('#')) {
      final int? value = int.tryParse(hex.substring(1), radix: 16);
      if (value != null) {
        return Color(0xFF000000 | value);
      }
    }
    return const Color(0xFFB7AEDB);
  }

  // -------------------- UI --------------------

  @override
  Widget build(BuildContext context) {
    final UserProfile? profile = ref.watch(userProvider).value;
    final ThemeData theme = Theme.of(context);
    final List<GarmentFit> fits = _computeFits(_height);
    final FitVerdict? overall = overallFitVerdict(
      fits.map((GarmentFit f) => f.verdict),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('试穿预览')),
      body: SafeArea(
        child: Column(
          children: <Widget>[
            // 试穿效果图（约占屏 70%）。
            Expanded(
              flex: 7,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: _compare ? _buildCompare(profile) : _buildSingle(profile),
              ),
            ),
            // 单品结论行（单人模式）。
            if (!_compare && fits.isNotEmpty) _buildVerdictChips(fits, theme),
            // 整体结论 + 身高滑块。
            _buildOverallBanner(overall, theme),
            _buildHeightSlider(theme),
            _buildCompareToggle(theme),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// 单人试穿画布。
  Widget _buildSingle(UserProfile? profile) {
    return BodyModelCanvas(
      heightCm: _height,
      profile: profile,
      layers: _buildLayers(_height),
    );
  }

  /// 对比模式：155 / 165 / 175 三身高并排，各标注身高与整体判断。
  Widget _buildCompare(UserProfile? profile) {
    return Row(
      children: kCompareHeights
          .map(
            (double h) => Expanded(
              child: _CompareColumn(
                heightCm: h,
                profile: profile,
                layers: _buildLayers(h),
                verdict: overallFitVerdict(
                  _computeFits(h).map((GarmentFit f) => f.verdict),
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  /// 单品结论徽标行。
  Widget _buildVerdictChips(List<GarmentFit> fits, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: fits
            .map(
              (GarmentFit f) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Color(f.verdict.colorValue).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${f.subcategory.isNotEmpty ? f.subcategory : f.category} · ${f.verdict.label}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Color(f.verdict.colorValue),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  /// 整体结论条。
  Widget _buildOverallBanner(FitVerdict? overall, ThemeData theme) {
    final String text;
    final Color color;
    if (overall == null) {
      text = '该搭配暂无可判断长度的单品（鞋 / 配饰 / 半身裙不做衣长判断）';
      color = theme.colorScheme.outline;
    } else {
      text = '整体：${overall.advice}';
      color = Color(overall.colorValue);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  /// 身高滑块（140 ~ 190cm）。
  Widget _buildHeightSlider(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: <Widget>[
          Icon(Icons.height, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          const Text('身高'),
          Expanded(
            child: Slider(
              min: BodyMetrics.kMinHeightCm,
              max: BodyMetrics.kMaxHeightCm,
              divisions: (BodyMetrics.kMaxHeightCm - BodyMetrics.kMinHeightCm)
                  .round(),
              label: '${_height.round()}cm',
              value: _height,
              onChanged: (double v) => setState(() => _height = v),
            ),
          ),
          SizedBox(
            width: 52,
            child: Text(
              '${_height.round()}cm',
              textAlign: TextAlign.end,
              style: theme.textTheme.titleSmall,
            ),
          ),
        ],
      ),
    );
  }

  /// 对比模式开关。
  Widget _buildCompareToggle(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SegmentedButton<bool>(
        segments: const <ButtonSegment<bool>>[
          ButtonSegment<bool>(
            value: false,
            icon: Icon(Icons.person_outline, size: 18),
            label: Text('单人调试'),
          ),
          ButtonSegment<bool>(
            value: true,
            icon: Icon(Icons.people_outline, size: 18),
            label: Text('三身高对比'),
          ),
        ],
        selected: <bool>{_compare},
        onSelectionChanged: (Set<bool> s) => setState(() => _compare = s.first),
      ),
    );
  }
}

/// 对比模式的单列（一个身高）。
class _CompareColumn extends StatelessWidget {
  final double heightCm;
  final UserProfile? profile;
  final List<GarmentLayer> layers;
  final FitVerdict? verdict;

  const _CompareColumn({
    required this.heightCm,
    required this.profile,
    required this.layers,
    required this.verdict,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        children: <Widget>[
          Text(
            '${heightCm.round()}cm',
            style: theme.textTheme.labelLarge,
          ),
          Expanded(
            child: BodyModelCanvas(
              heightCm: heightCm,
              profile: profile,
              layers: layers,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            verdict?.label ?? '—',
            style: theme.textTheme.labelMedium?.copyWith(
              color: verdict == null
                  ? theme.colorScheme.outline
                  : Color(verdict!.colorValue),
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
