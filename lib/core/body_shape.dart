/// 体型 / 身形推导（**纯函数，可单元测试**）。
///
/// LLM 推荐 Prompt 的 `[PROFILE]` 段需要「体型」信息（如「标准身材 / 梨型」），
/// 本模块由档案中已有的身高 / 体重 / 三围推导，**不新增数据采集、不存储推断
/// 结果**（每次推荐时实时计算，避免与档案数据不一致）。
///
/// 隐私：全部为端侧算术，无网络、无日志。
class BodyShape {
  BodyShape._();

  /// BMI 分档阈值（中国成人标准）。
  static const double kBmiThin = 18.5;
  static const double kBmiNormal = 24.0;
  static const double kBmiOverweight = 28.0;

  /// 身体质量指数 = 体重(kg) / 身高(m)^2；数据不足返回 null。
  static double? bmi({required double? heightCm, required double? weightKg}) {
    if (heightCm == null || weightKg == null) return null;
    if (heightCm <= 0 || weightKg <= 0) return null;
    final double m = heightCm / 100.0;
    return weightKg / (m * m);
  }

  /// BMI -> 体型中文标签（偏瘦 / 标准 / 微胖 / 丰满）；无数据返回空串。
  ///
  /// 阈值：`< 18.5` 偏瘦，`18.5 ~ 23.9` 标准，`24 ~ 27.9` 微胖，`>= 28` 丰满。
  static String bodyTypeLabel(double? bmiValue) {
    if (bmiValue == null) return '';
    if (bmiValue < kBmiThin) return '偏瘦';
    if (bmiValue < kBmiNormal) return '标准';
    if (bmiValue < kBmiOverweight) return '微胖';
    return '丰满';
  }

  /// 由身高体重直接推导体型标签（内部组合 [bmi] + [bodyTypeLabel]）。
  static String bodyTypeOf({double? heightCm, double? weightKg}) =>
      bodyTypeLabel(bmi(heightCm: heightCm, weightKg: weightKg));

  /// 三围 -> 身形中文标签（梨型 / 苹果型 / 沙漏型 / 直筒型）；数据不足返回空串。
  ///
  /// 判定（单位 cm，容忍 5cm 误差）：
  /// - 臀围比胸围大 5cm 以上 → 梨型（下半身偏丰，宜上半身增加体积感）；
  /// - 胸围比臀围大 5cm 以上 → 苹果型（上身偏丰，宜强调腰线以下）；
  /// - 胸臀接近，且胸/臀与腰的差值明显（≥18 / ≥25cm）→ 沙漏型；
  /// - 其余 → 直筒型（H 型，宜制造腰线）。
  static String bodyShapeLabel({
    required double? bust,
    required double? waist,
    required double? hip,
  }) {
    if (bust == null || waist == null || hip == null) return '';
    if (bust <= 0 || waist <= 0 || hip <= 0) return '';
    const double tolerance = 5.0;
    if (hip - bust > tolerance) return '梨型';
    if (bust - hip > tolerance) return '苹果型';
    final double bustWaist = bust - waist;
    final double hipWaist = hip - waist;
    if (bustWaist >= 18 || hipWaist >= 25) return '沙漏型';
    return '直筒型';
  }

  /// 组装 Prompt 用的一句话体型描述（如「标准身材(BMI 20.8)，梨型」）。
  ///
  /// 无有效数据时返回空串（Prompt 中该片段会被省略）。
  static String describe({
    required double? heightCm,
    required double? weightKg,
    double? bust,
    double? waist,
    double? hip,
  }) {
    final double? bmiValue = bmi(heightCm: heightCm, weightKg: weightKg);
    final List<String> parts = <String>[];
    final String type = bodyTypeLabel(bmiValue);
    if (type.isNotEmpty) {
      // toStringAsFixed 自带四舍五入，避免浮点噪声（如 20.799999）。
      parts.add('$type身材(BMI ${bmiValue!.toStringAsFixed(1)})');
    }
    final String shape = bodyShapeLabel(bust: bust, waist: waist, hip: hip);
    if (shape.isNotEmpty) parts.add(shape);
    return parts.join('，');
  }
}
