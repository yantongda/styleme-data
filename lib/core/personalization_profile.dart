import '../models/wardrobe_item.dart';

/// 用户画像：从反馈**增量归纳**的偏好摘要（可读标签 → 偏好分数）。
///
/// 与 [PersonalizationModel]（MLP 全量训练）的关系：
/// - MLP 全量训练：服装/样本越来越多后，每次全量重训既耗时又重复学习旧样本；
/// - 本画像：**增量更新**（O(1)），每次反馈只累加对应维度的偏好分，直接用于
///   推荐重排，无需训练；持久化为「记忆文档」（profile.json），可读、可归纳。
///   （2026-09-29 需求：自我升级训练全自动 + 避免全量重训，用画像总结归纳。）
///
/// 打分语义：label=1（接受）记 +1，label=0（拒绝）记 -1，同一标签多次累加。
/// 分数越高表示越偏好。
class PersonalizationProfile {
  /// 颜色偏好（中文颜色名 → 分数，如「白」→ 3.0）。
  final Map<String, double> colorScores;

  /// 品类偏好（品类码 → 分数，如「top」→ 2.0）。
  final Map<String, double> categoryScores;

  /// 子品类偏好（子品类码 → 分数，如「shirt」→ 1.0）。
  final Map<String, double> subcategoryScores;

  /// 材质偏好（中文材质名 → 分数，如「棉」→ 2.0）。
  final Map<String, double> materialScores;

  /// 场合偏好（场合名 → 分数）。
  final Map<String, double> occasionScores;

  /// 已归纳的反馈条数（增量计数，用于「记忆文档」展示）。
  final int feedbackCount;

  const PersonalizationProfile({
    this.colorScores = const <String, double>{},
    this.categoryScores = const <String, double>{},
    this.subcategoryScores = const <String, double>{},
    this.materialScores = const <String, double>{},
    this.occasionScores = const <String, double>{},
    this.feedbackCount = 0,
  });

  /// 空画像。
  factory PersonalizationProfile.empty() => const PersonalizationProfile();

  /// 是否无任何偏好（无有效反馈）。
  bool get isEmpty =>
      feedbackCount == 0 &&
      colorScores.isEmpty &&
      categoryScores.isEmpty &&
      subcategoryScores.isEmpty &&
      materialScores.isEmpty &&
      occasionScores.isEmpty;

  // ---------------- 增量更新 ----------------

  /// 增量更新：把一次反馈（[label] 1=接受 / 0=拒绝）累加到对应维度。
  ///
  /// 返回新画像（不可变，便于并发安全）；O(1) 复杂度，不重训。
  PersonalizationProfile update(
    WardrobeItem item,
    String occasion,
    double label,
  ) {
    final double delta = label >= 0.5 ? 1.0 : -1.0;

    Map<String, double> bump(Map<String, double> src, String? key) {
      final Map<String, double> m = Map<String, double>.from(src);
      if (key == null || key.isEmpty) return m;
      m[key] = (m[key] ?? 0) + delta;
      return m;
    }

    return PersonalizationProfile(
      colorScores: bump(colorScores, item.color.isEmpty ? null : item.color),
      categoryScores:
          bump(categoryScores, item.category.isEmpty ? null : item.category),
      subcategoryScores: bump(
          subcategoryScores, item.subcategory.isEmpty ? null : item.subcategory),
      materialScores:
          bump(materialScores, item.material.isEmpty ? null : item.material),
      occasionScores: occasion.isEmpty
          ? occasionScores
          : bump(occasionScores, occasion),
      feedbackCount: feedbackCount + 1,
    );
  }

  // ---------------- 打分 ----------------

  /// 单品偏好得分：命中维度的偏好分累加（越高越喜欢，未命中为 0）。
  double scoreOf(WardrobeItem item, String occasion) {
    double s = 0;
    if (item.color.isNotEmpty) s += colorScores[item.color] ?? 0;
    if (item.category.isNotEmpty) s += categoryScores[item.category] ?? 0;
    if (item.subcategory.isNotEmpty) {
      s += subcategoryScores[item.subcategory] ?? 0;
    }
    if (item.material.isNotEmpty) s += materialScores[item.material] ?? 0;
    if (occasion.isNotEmpty) s += occasionScores[occasion] ?? 0;
    return s;
  }

  // ---------------- 归纳摘要（记忆文档文本） ----------------

  /// 归纳摘要：把画像转成可读文本，供设置页展示与「记忆文档」落盘。
  String summary() {
    if (isEmpty) return '暂无偏好画像';
    final List<String> parts = <String>[];
    final String color = _top(colorScores, 3);
    if (color.isNotEmpty) parts.add('颜色：$color');
    final String cat = _top(categoryScores, 3);
    if (cat.isNotEmpty) parts.add('品类：$cat');
    final String mat = _top(materialScores, 3);
    if (mat.isNotEmpty) parts.add('材质：$mat');
    final String occ = _top(occasionScores, 3);
    if (occ.isNotEmpty) parts.add('场合：$occ');
    return parts.isEmpty ? '暂无偏好画像' : parts.join('\n');
  }

  /// 取偏好分数最高的前 [n] 项，格式「键(±分)」；正分在前。
  static String _top(Map<String, double> scores, int n) {
    if (scores.isEmpty) return '';
    final List<MapEntry<String, double>> sorted = scores.entries.toList()
      ..sort((MapEntry<String, double> a, MapEntry<String, double> b) =>
          b.value.compareTo(a.value));
    return sorted
        .take(n)
        .map((MapEntry<String, double> e) =>
            '${e.key}(${e.value > 0 ? '+' : ''}${e.value.toStringAsFixed(0)})')
        .join('、');
  }

  // ---------------- 序列化 ----------------

  Map<String, dynamic> toJson() => <String, dynamic>{
        'color': colorScores,
        'category': categoryScores,
        'subcategory': subcategoryScores,
        'material': materialScores,
        'occasion': occasionScores,
        'count': feedbackCount,
      };

  static PersonalizationProfile fromJson(Map<String, dynamic> json) {
    Map<String, double> asMap(Object? v) {
      if (v is! Map) return const <String, double>{};
      return v.map((Object? k, Object? e) =>
          MapEntry<String, double>(k.toString(), (e as num?)?.toDouble() ?? 0));
    }

    return PersonalizationProfile(
      colorScores: asMap(json['color']),
      categoryScores: asMap(json['category']),
      subcategoryScores: asMap(json['subcategory']),
      materialScores: asMap(json['material']),
      occasionScores: asMap(json['occasion']),
      feedbackCount: (json['count'] as num?)?.toInt() ?? 0,
    );
  }
}
