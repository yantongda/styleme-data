import 'body_metrics.dart';

/// 衣物在身体上的起量锚点。
enum GarmentAnchor {
  /// 高肩点（HPS，颈侧点）：上衣 / 外套的长度起量点。
  hps,

  /// 腰围线：下装（裤 / 裙）的起量点。
  waist,

  /// 脚底：鞋类（不做长度判断，按脚位摆放）。
  foot,

  /// 头部：帽 / 眼镜等配饰。
  head,
}

/// 衣物物理规格（**纯 Dart，可单元测试**）。
///
/// 当前项目未采集衣物尺码，故按**子分类的常规成衣尺寸**估算，并给出
/// 「该版型设计所参照的衣摆位置」[targetHemFraction]（衣摆离地高度 / 身高）。
///
/// 期望长度 = (锚点离地高度 − 期望衣摆离地高度)，随身高线性变化；
/// 实际长度固定 → 身高越高，同一件衣服相对越短。这就是滑块能改变
/// 衣长判断的原理。
class GarmentSpec {
  /// 起量锚点。
  final GarmentAnchor anchor;

  /// 衣物长度（cm）。
  final double lengthCm;

  /// 衣物宽度（cm）。
  final double widthCm;

  /// 期望衣摆所在的离地高度 / 身高（0~1）。
  ///
  /// 该版型的「黄金衣摆位」，例如 T 恤约 0.43（盖过臀部到大腿上部）、
  /// 大衣约 0.285（及膝）。
  final double targetHemFraction;

  const GarmentSpec({
    required this.anchor,
    required this.lengthCm,
    required this.widthCm,
    required this.targetHemFraction,
  });

  /// 锚点的离地高度 / 身高（见 [GarmentAnchor]）。
  double get anchorFraction {
    switch (anchor) {
      case GarmentAnchor.hps:
        return 0.845;
      case GarmentAnchor.waist:
        return 0.630;
      case GarmentAnchor.foot:
        return 0.039;
      case GarmentAnchor.head:
        return 0.870;
    }
  }
}

/// 按分类 / 子分类查衣物规格；未知子分类回退到该分类的默认规格。
GarmentSpec garmentSpecFor(String category, String subcategory) {
  final GarmentSpec? exact = _kGarmentSpecs['$category.$subcategory'];
  if (exact != null) return exact;
  return _kCategoryDefaults[category] ?? _kFallback;
}

/// 子分类 → 规格表（数值为常规成衣 M 码的物理尺寸）。
const Map<String, GarmentSpec> _kGarmentSpecs = <String, GarmentSpec>{
  // -------------------- 上衣 --------------------
  'top.tshirt': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 68,
    widthCm: 52,
    targetHemFraction: 0.430,
  ),
  'top.shirt': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 72,
    widthCm: 52,
    targetHemFraction: 0.425,
  ),
  'top.polo': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 68,
    widthCm: 50,
    targetHemFraction: 0.430,
  ),
  'top.sweater': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 66,
    widthCm: 52,
    targetHemFraction: 0.435,
  ),
  'top.hoodie': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 70,
    widthCm: 56,
    targetHemFraction: 0.430,
  ),
  'top.vest': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 60,
    widthCm: 48,
    targetHemFraction: 0.450,
  ),
  'top.blouse': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 64,
    widthCm: 50,
    targetHemFraction: 0.435,
  ),

  // -------------------- 外套 --------------------
  'outer.jacket': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 68,
    widthCm: 56,
    targetHemFraction: 0.435,
  ),
  'outer.coat': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 95,
    widthCm: 58,
    targetHemFraction: 0.285,
  ),
  'outer.windbreaker': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 88,
    widthCm: 56,
    targetHemFraction: 0.310,
  ),
  'outer.down': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 82,
    widthCm: 58,
    targetHemFraction: 0.330,
  ),
  'outer.suit': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 74,
    widthCm: 54,
    targetHemFraction: 0.415,
  ),
  'outer.cardigan': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 72,
    widthCm: 54,
    targetHemFraction: 0.420,
  ),

  // -------------------- 下装 --------------------
  'bottom.jeans': GarmentSpec(
    anchor: GarmentAnchor.waist,
    lengthCm: 100,
    widthCm: 40,
    targetHemFraction: 0.060,
  ),
  'bottom.trousers': GarmentSpec(
    anchor: GarmentAnchor.waist,
    lengthCm: 100,
    widthCm: 40,
    targetHemFraction: 0.050,
  ),
  'bottom.shorts': GarmentSpec(
    anchor: GarmentAnchor.waist,
    lengthCm: 45,
    widthCm: 42,
    targetHemFraction: 0.360,
  ),
  'bottom.skirt': GarmentSpec(
    anchor: GarmentAnchor.waist,
    lengthCm: 52,
    widthCm: 44,
    targetHemFraction: 0.330,
  ),
  'bottom.leggings': GarmentSpec(
    anchor: GarmentAnchor.waist,
    lengthCm: 95,
    widthCm: 36,
    targetHemFraction: 0.060,
  ),

  // -------------------- 鞋（不做长度判断，仅用于摆放） --------------------
  'shoes.sneakers': GarmentSpec(
    anchor: GarmentAnchor.foot,
    lengthCm: 28,
    widthCm: 11,
    targetHemFraction: 0.0,
  ),
  'shoes.leather': GarmentSpec(
    anchor: GarmentAnchor.foot,
    lengthCm: 28,
    widthCm: 10,
    targetHemFraction: 0.0,
  ),
  'shoes.casual': GarmentSpec(
    anchor: GarmentAnchor.foot,
    lengthCm: 27,
    widthCm: 10,
    targetHemFraction: 0.0,
  ),
  'shoes.highheel': GarmentSpec(
    anchor: GarmentAnchor.foot,
    lengthCm: 25,
    widthCm: 9,
    targetHemFraction: 0.0,
  ),
  'shoes.boots': GarmentSpec(
    anchor: GarmentAnchor.foot,
    lengthCm: 26,
    widthCm: 14,
    targetHemFraction: 0.0,
  ),
  'shoes.sandals': GarmentSpec(
    anchor: GarmentAnchor.foot,
    lengthCm: 26,
    widthCm: 9,
    targetHemFraction: 0.0,
  ),
  'shoes.slippers': GarmentSpec(
    anchor: GarmentAnchor.foot,
    lengthCm: 26,
    widthCm: 9,
    targetHemFraction: 0.0,
  ),
};

/// 分类默认规格（子分类缺失时使用）。
const Map<String, GarmentSpec> _kCategoryDefaults = <String, GarmentSpec>{
  'top': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 68,
    widthCm: 52,
    targetHemFraction: 0.430,
  ),
  'outer': GarmentSpec(
    anchor: GarmentAnchor.hps,
    lengthCm: 72,
    widthCm: 56,
    targetHemFraction: 0.410,
  ),
  'bottom': GarmentSpec(
    anchor: GarmentAnchor.waist,
    lengthCm: 100,
    widthCm: 40,
    targetHemFraction: 0.055,
  ),
  'shoes': GarmentSpec(
    anchor: GarmentAnchor.foot,
    lengthCm: 27,
    widthCm: 10,
    targetHemFraction: 0.0,
  ),
  'accessory': GarmentSpec(
    anchor: GarmentAnchor.head,
    lengthCm: 18,
    widthCm: 20,
    targetHemFraction: 0.0,
  ),
};

/// 兜底规格（分类也未命中时）：与上装默认一致。
const GarmentSpec _kFallback = GarmentSpec(
  anchor: GarmentAnchor.hps,
  lengthCm: 68,
  widthCm: 52,
  targetHemFraction: 0.430,
);

/// 衣长判断结论。
enum GarmentFitStatus {
  /// 偏短。
  tooShort,

  /// 合适。
  fit,

  /// 偏长。
  tooLong,

  /// 不适用（鞋 / 配饰不做长度判断）。
  notApplicable,
}

/// 结论色值（偏短=橙、合适=绿、偏长=蓝、不适用=灰），供 UI 直接使用。
///
/// 返回具体颜色值而非主题色，便于在纯 Dart 层单测。
int garmentFitColorValue(GarmentFitStatus status) {
  switch (status) {
    case GarmentFitStatus.tooShort:
      return 0xFFF59E0B; // amber 500
    case GarmentFitStatus.fit:
      return 0xFF10B981; // emerald 500
    case GarmentFitStatus.tooLong:
      return 0xFF6366F1; // indigo 500
    case GarmentFitStatus.notApplicable:
      return 0xFF9CA3AF; // gray 400
  }
}

/// 衣长判断结果。
class GarmentFitResult {
  /// 判断结论。
  final GarmentFitStatus status;

  /// 实际衣长 / 期望衣长。<1 偏短，>1 偏长。
  final double ratio;

  /// 期望衣长（cm，随身高变化）。
  final double expectedCm;

  /// 衣物实际长度（cm，固定）。
  final double actualCm;

  const GarmentFitResult({
    required this.status,
    required this.ratio,
    required this.expectedCm,
    required this.actualCm,
  });

  /// 结论中文标签（偏短 / 合适 / 偏长 / —）。
  String get label {
    switch (status) {
      case GarmentFitStatus.tooShort:
        return '偏短';
      case GarmentFitStatus.fit:
        return '合适';
      case GarmentFitStatus.tooLong:
        return '偏长';
      case GarmentFitStatus.notApplicable:
        return '—';
    }
  }

  /// 结论色（偏短=橙、合适=绿、偏长=蓝灰），供 UI 直接使用。
  int get colorValue => garmentFitColorValue(status);

  /// 一句话建议（供 UI 展示）。
  String get advice {
    switch (status) {
      case GarmentFitStatus.tooShort:
        return '衣长约比合适长度短 ${_diffCm().toStringAsFixed(0)}cm，会显得比例偏短';
      case GarmentFitStatus.fit:
        return '衣长与当前身高的比例协调';
      case GarmentFitStatus.tooLong:
        return '衣长约比合适长度长 ${_diffCm().toStringAsFixed(0)}cm，会压身高';
      case GarmentFitStatus.notApplicable:
        return '该品类不做衣长判断';
    }
  }

  double _diffCm() => (actualCm - expectedCm).abs();
}

/// 判断阈值：实际 / 期望 < [kTooShortRatio] 判偏短，> [kTooLongRatio] 判偏长。
const double kTooShortRatio = 0.90;
const double kTooLongRatio = 1.12;

/// 计算期望衣长（cm）：锚点离地高度 − 期望衣摆离地高度。
///
/// 与身高成正比——身高越高，需要的衣长越长。
double expectedLengthCm(GarmentSpec spec, double heightCm) {
  return (spec.anchorFraction - spec.targetHemFraction) * heightCm;
}

/// 评估单件衣物的衣长是否合适。
///
/// - [category] / [subcategory]：衣物分类码（与衣橱一致）；
/// - [heightCm]：当前身高（滑块值）。
///
/// 鞋类与配饰不做长度判断，返回 [GarmentFitStatus.notApplicable]。
GarmentFitResult evaluateGarmentFit({
  required String category,
  required String subcategory,
  required double heightCm,
}) {
  final GarmentSpec spec = garmentSpecFor(category, subcategory);
  final double actual = spec.lengthCm;

  if (category == 'shoes' || category == 'accessory') {
    return GarmentFitResult(
      status: GarmentFitStatus.notApplicable,
      ratio: 1.0,
      expectedCm: actual,
      actualCm: actual,
    );
  }

  final double expected = expectedLengthCm(spec, heightCm);
  if (expected <= 0) {
    return GarmentFitResult(
      status: GarmentFitStatus.notApplicable,
      ratio: 1.0,
      expectedCm: expected,
      actualCm: actual,
    );
  }
  final double ratio = actual / expected;
  final GarmentFitStatus status = ratio < kTooShortRatio
      ? GarmentFitStatus.tooShort
      : (ratio > kTooLongRatio ? GarmentFitStatus.tooLong : GarmentFitStatus.fit);
  return GarmentFitResult(
    status: status,
    ratio: ratio,
    expectedCm: expected,
    actualCm: actual,
  );
}

/// 一套搭配的整体衣长评价：取所有可做判断的单品中最差的一档
/// （偏长 > 偏短 > 合适，因为压身高比显短更容易被察觉）。
///
/// 无可判断单品时返回 notApplicable。
GarmentFitStatus overallFitStatus(Iterable<GarmentFitResult> results) {
  GarmentFitStatus worst = GarmentFitStatus.notApplicable;
  for (final GarmentFitResult r in results) {
    if (r.status == GarmentFitStatus.notApplicable) continue;
    if (worst == GarmentFitStatus.notApplicable || r.status == GarmentFitStatus.tooLong) {
      worst = r.status;
      continue;
    }
    // 已有结论时：偏长保留；否则偏短优先于合适。
    if (worst == GarmentFitStatus.fit && r.status == GarmentFitStatus.tooShort) {
      worst = GarmentFitStatus.tooShort;
    }
  }
  return worst;
}

/// 把身高限制在合法区间（[BodyMetrics.kMinHeightCm] ~ [kMaxHeightCm]）。
double clampHeight(double cm) => cm
    .clamp(BodyMetrics.kMinHeightCm, BodyMetrics.kMaxHeightCm)
    .toDouble();
