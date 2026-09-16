import '../core/body_metrics.dart';
import '../models/item_measurements.dart';

/// 试穿衣物的长度判断类型（决定衣摆位置换算与判断规则）。
enum FitGarmentType {
  /// 上衣 / 外套：自高肩点（HPS）起量。
  top,

  /// 连衣裙：自高肩点起量，裙摆位置判断。
  dress,

  /// 裤装：自腰头起量，裤脚位置判断。
  pant,
}

/// 判断等级。
enum FitVerdictLevel {
  /// 偏短。
  tooShort,

  /// 合适。
  fit,

  /// 偏长（裤装下摆超长即「拖地」）。
  tooLong,
}

/// 衣长判断结论（纯数据，UI 直接可用）。
class FitVerdict {
  /// 判断等级。
  final FitVerdictLevel level;

  /// 简短标签：偏短 / 合适 / 偏长 / 拖地。
  final String label;

  /// 一句话建议（如「偏短，可能露腰」）。
  final String advice;

  /// 结论色值：偏短=橙、合适=绿、偏长=蓝（与项目既有衣长结论配色一致）。
  final int colorValue;

  const FitVerdict({
    required this.level,
    required this.label,
    required this.advice,
    required this.colorValue,
  });

  /// 是否合适。
  bool get isFit => level == FitVerdictLevel.fit;

  @override
  String toString() => 'FitVerdict($label, $advice)';
}

/// 衣长判断的共用结论常量。
const FitVerdict _kTopShort = FitVerdict(
  level: FitVerdictLevel.tooShort,
  label: '偏短',
  advice: '偏短，可能露腰',
  colorValue: 0xFFF59E0B,
);
const FitVerdict _kFit = FitVerdict(
  level: FitVerdictLevel.fit,
  label: '合适',
  advice: '长度与身高比例协调',
  colorValue: 0xFF10B981,
);
const FitVerdict _kTopLong = FitVerdict(
  level: FitVerdictLevel.tooLong,
  label: '偏长',
  advice: '偏长，会压身高',
  colorValue: 0xFF6366F1,
);
const FitVerdict _kDressShort = FitVerdict(
  level: FitVerdictLevel.tooShort,
  label: '偏短',
  advice: '偏短，裙摆在膝盖以上',
  colorValue: 0xFFF59E0B,
);
const FitVerdict _kDressLong = FitVerdict(
  level: FitVerdictLevel.tooLong,
  label: '偏长',
  advice: '偏长，裙摆接近脚踝',
  colorValue: 0xFF6366F1,
);
const FitVerdict _kPantShort = FitVerdict(
  level: FitVerdictLevel.tooShort,
  label: '偏短',
  advice: '偏短，会露出脚踝',
  colorValue: 0xFFF59E0B,
);
const FitVerdict _kPantLong = FitVerdict(
  level: FitVerdictLevel.tooLong,
  label: '拖地',
  advice: '拖地，裤脚会堆积磨损',
  colorValue: 0xFF6366F1,
);

/// 长度计算引擎（**纯函数、全本地、可单测**）。
///
/// 核心概念「衣摆位置比例」（hem position）：
/// - 上衣 / 连衣裙：衣长 ÷ 身高 —— 同一件衣服，身高越高衣长占比越小，
///   越容易显短；
/// - 裤装：裤长 ÷ 腿长（腰到地 ≈ [kLegLengthFactor] × 身高，与人体模型
///   [BodyMetrics.waist] 锚点一致）—— 裤长接近腿长时裤脚恰好触地，
///   超过 1.02 即拖地。
///
/// 判断规则（与产品规格一致）：
/// - 上衣：`< 0.35 偏短`，`0.35 ~ 0.48 合适`，`> 0.48 偏长`；
/// - 连衣裙：`< 0.50 偏短`，`0.50 ~ 0.75 合适`，`> 0.75 偏长`；
/// - 裤装：`< 0.92 偏短`，`0.92 ~ 1.02 合适`，`> 1.02 拖地`。
class FitCalculator {
  FitCalculator._();

  /// 腿长（腰到地）占身高的比例，与 [BodyMetrics.waist]（0.630 × 身高）
  /// 锚点一致，保证判断与人体模型的视觉落位相互印证。
  static const double kLegLengthFactor = 0.63;

  /// 上衣判断阈值。
  static const double kTopShortThreshold = 0.35;
  static const double kTopLongThreshold = 0.48;

  /// 连衣裙判断阈值。
  static const double kDressShortThreshold = 0.50;
  static const double kDressLongThreshold = 0.75;

  /// 裤装判断阈值。
  static const double kPantShortThreshold = 0.92;
  static const double kPantLongThreshold = 1.02;
}

/// 计算衣摆位置比例（见 [FitCalculator] 类文档）。
///
/// - [clothingLength]：衣物长度（cm，录入值或品类默认值）；
/// - [height]：身高（cm，试穿滑块值）；
/// - [type]：判断类型，决定换算分母（上衣/连衣裙 → 身高；裤装 → 腿长）。
double calculateHemPosition(
  double clothingLength,
  double height, {
  FitGarmentType type = FitGarmentType.top,
}) {
  if (clothingLength <= 0 || height <= 0) return 0;
  switch (type) {
    case FitGarmentType.top:
    case FitGarmentType.dress:
      return clothingLength / height;
    case FitGarmentType.pant:
      return clothingLength / (height * FitCalculator.kLegLengthFactor);
  }
}

/// 上衣长度判断：`< 0.35 偏短`，`0.35 ~ 0.48 合适`，`> 0.48 偏长`。
FitVerdict judgeTopLength(double hemPosition) {
  if (hemPosition < FitCalculator.kTopShortThreshold) return _kTopShort;
  if (hemPosition > FitCalculator.kTopLongThreshold) return _kTopLong;
  return _kFit;
}

/// 连衣裙长度判断：`< 0.50 偏短`，`0.50 ~ 0.75 合适`，`> 0.75 偏长`。
FitVerdict judgeDressLength(double hemPosition) {
  if (hemPosition < FitCalculator.kDressShortThreshold) return _kDressShort;
  if (hemPosition > FitCalculator.kDressLongThreshold) return _kDressLong;
  return _kFit;
}

/// 裤装长度判断：`< 0.92 偏短`，`0.92 ~ 1.02 合适`，`> 1.02 拖地`。
FitVerdict judgePantLength(double hemPosition) {
  if (hemPosition < FitCalculator.kPantShortThreshold) return _kPantShort;
  if (hemPosition > FitCalculator.kPantLongThreshold) return _kPantLong;
  return _kFit;
}

/// 按类型分发判断（上衣 → [judgeTopLength]，连衣裙 → [judgeDressLength]，
/// 裤装 → [judgePantLength]）。
FitVerdict judgeGarmentLength(FitGarmentType type, double hemPosition) {
  switch (type) {
    case FitGarmentType.top:
      return judgeTopLength(hemPosition);
    case FitGarmentType.dress:
      return judgeDressLength(hemPosition);
    case FitGarmentType.pant:
      return judgePantLength(hemPosition);
  }
}

/// 由衣物分类码映射长度判断类型；返回 null 表示不做长度判断。
///
/// 规则：
/// - `top` / `outer` → 上衣规则；
/// - 子分类「连衣裙」（任意分类，标签兜底系统把连衣裙归入 top）→ 连衣裙规则；
/// - `bottom` 且子分类含「裤」或裤装码 → 裤装规则；
/// - 半身裙 / 鞋 / 配饰 → 不判断（半身裙长度与整体身高比例关系弱，
///   判断噪音大，暂不给出结论）。
FitGarmentType? fitGarmentTypeFor(String category, String subcategory) {
  if (subcategory == '连衣裙' || subcategory == 'dress') {
    return FitGarmentType.dress;
  }
  switch (category) {
    case 'top':
    case 'outer':
      return FitGarmentType.top;
    case 'bottom':
      const List<String> pantCodes = <String>[
        'jeans', 'trousers', 'shorts', 'leggings',
        '牛仔裤', '休闲裤', '短裤', '打底裤', '裤',
      ];
      if (pantCodes.contains(subcategory) || subcategory.contains('裤')) {
        return FitGarmentType.pant;
      }
      return null; // 半身裙等。
    default:
      return null; // 鞋 / 配饰。
  }
}

/// 单件衣物的完整试穿计算结果（引擎输出，UI 与画布共用）。
class GarmentFit {
  /// 所属衣物分类码。
  final String category;

  /// 子分类码。
  final String subcategory;

  /// 判断类型。
  final FitGarmentType type;

  /// 生效长度（cm）：录入值优先，品类默认值兜底（见 [effectiveLengthFor]）。
  final double lengthCm;

  /// 展示宽度（cm）。
  final double widthCm;

  /// 衣摆位置比例。
  final double hemPosition;

  /// 长度判断结论。
  final FitVerdict verdict;

  const GarmentFit({
    required this.category,
    required this.subcategory,
    required this.type,
    required this.lengthCm,
    required this.widthCm,
    required this.hemPosition,
    required this.verdict,
  });

  /// 由衣物分类 + 录入尺寸 + 身高计算（试穿预览的主入口）。
  factory GarmentFit.compute({
    required String category,
    required String subcategory,
    required double heightCm,
    ItemMeasurements? measurements,
  }) {
    final FitGarmentType type =
        fitGarmentTypeFor(category, subcategory) ?? FitGarmentType.top;
    final double length = effectiveLengthFor(
          category: category,
          subcategory: subcategory,
          measurements: measurements,
        ) ??
        0;
    final double width = defaultGarmentWidth(
      category: category,
      subcategory: subcategory,
    );
    final double hem = calculateHemPosition(length, heightCm, type: type);
    return GarmentFit(
      category: category,
      subcategory: subcategory,
      type: type,
      lengthCm: length,
      widthCm: width,
      hemPosition: hem,
      verdict: judgeGarmentLength(type, hem),
    );
  }
}

/// 一套搭配的整体结论：取各单品判断中最差的一档
/// （偏长 / 拖地 > 偏短 > 合适——压身高比显短更容易被察觉）。
///
/// [results] 为空时返回 null（无可判断单品）。
FitVerdict? overallFitVerdict(Iterable<FitVerdict> results) {
  FitVerdict? worst;
  for (final FitVerdict v in results) {
    if (worst == null) {
      worst = v;
      continue;
    }
    // 排序权重：偏长(2) > 偏短(1) > 合适(0)。
    final int wNew = v.level == FitVerdictLevel.tooLong
        ? 2
        : (v.level == FitVerdictLevel.tooShort ? 1 : 0);
    final int wOld = worst.level == FitVerdictLevel.tooLong
        ? 2
        : (worst.level == FitVerdictLevel.tooShort ? 1 : 0);
    if (wNew > wOld) worst = v;
  }
  return worst;
}

/// 把身高限制在滑块合法区间（`BodyMetrics.kMinHeightCm` ~ `kMaxHeightCm`，即 150~190cm）。
///
/// 此前硬编码 `140...190`，与人体模型 [BodyMetrics] 的合法区间（下限 150）不一致，
/// 会让 140~150 段的身高落进模型未定义的区间，导致轮廓与围度推算失真。
/// 现统一以 [BodyMetrics] 为唯一来源。
double clampPreviewHeight(double cm) =>
    cm.clamp(BodyMetrics.kMinHeightCm, BodyMetrics.kMaxHeightCm).toDouble();
