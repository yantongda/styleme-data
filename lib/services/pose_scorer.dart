import '../core/body_shape.dart';
import '../models/pose_template.dart';
import '../models/user_profile.dart';
import '../models/wardrobe_item.dart';
import 'fit_calculator.dart';

/// 四项权重（产品规格：搭配 0.35 + 场合 0.25 + 身材 0.20 + 偏好 0.20）。
const double kPoseWeightOutfit = 0.35;
const double kPoseWeightOccasion = 0.25;
const double kPoseWeightBody = 0.20;
const double kPoseWeightPreference = 0.20;

/// 缺失数据时的中性分（不偏向任何 POSE，避免「没数据就判死」）。
const double kPoseNeutral = 0.6;

/// 偏好项的中性分（未积累到该 POSE 的数据时使用）。
const double kPoseNeutralPreference = 0.5;

/// 搭配特征（由一套搭配的单品列表推导）。
///
/// 各标志**允许同时为真**：例如「衬衫 + 牛仔裤 + 大衣」同时是 top / pants / outer。
class OutfitFeatures {
  /// 连衣裙（子分类 连衣裙 / dress，或长度判断类型为 dress）。
  final bool dress;

  /// 半身裙（下装但非裤装）。
  final bool skirt;

  /// 裤装。
  final bool pants;

  /// 外套。
  final bool outer;

  /// 上装（含连衣裙之外的 top 类）。
  final bool top;

  /// 参与搭配的单品数（含鞋与配饰）。
  final int itemCount;

  const OutfitFeatures({
    this.dress = false,
    this.skirt = false,
    this.pants = false,
    this.outer = false,
    this.top = false,
    this.itemCount = 0,
  });

  /// 由单品列表推导（分类码取自衣橱枚举；鞋与配饰不计入特征）。
  factory OutfitFeatures.of(Iterable<WardrobeItem> items) {
    bool dress = false, skirt = false, pants = false, outer = false, top = false;
    int count = 0;
    for (final WardrobeItem it in items) {
      count++;
      final FitGarmentType? t =
          fitGarmentTypeFor(it.category, it.subcategory);
      final bool isDress = it.subcategory == '连衣裙' ||
          it.subcategory == 'dress' ||
          t == FitGarmentType.dress;
      if (isDress) {
        dress = true;
        continue;
      }
      if (it.category == 'outer') {
        outer = true;
        continue;
      }
      if (it.category == 'bottom') {
        if (t == FitGarmentType.pant) {
          pants = true;
        } else {
          skirt = true; // 下装但非裤装 → 半身裙类。
        }
        continue;
      }
      if (t == FitGarmentType.top) top = true;
    }
    return OutfitFeatures(
      dress: dress,
      skirt: skirt,
      pants: pants,
      outer: outer,
      top: top,
      itemCount: count,
    );
  }

  /// 出现的搭配特征键（与 [kOutfitFeatureKeys] 同口径）。
  Set<String> get keys => <String>{
        if (dress) 'dress',
        if (skirt) 'skirt',
        if (pants) 'pants',
        if (outer) 'outer',
        if (top) 'top',
      };

  @override
  String toString() => 'OutfitFeatures(${keys.join('/')}, items=$itemCount)';
}

/// 单个 POSE 的评分（含四个分项，便于调试、UI 解释与「显瘦姿势」这类按单项选择）。
class PoseScore {
  /// 对应的 POSE 模板。
  final PoseTemplate pose;

  /// 搭配匹配度。
  final double outfit;

  /// 场合匹配度。
  final double occasion;

  /// 身材匹配度。
  final double body;

  /// 用户偏好度。
  final double preference;

  /// 加权总分。
  final double total;

  const PoseScore({
    required this.pose,
    required this.outfit,
    required this.occasion,
    required this.body,
    required this.preference,
    required this.total,
  });

  @override
  String toString() =>
      'PoseScore(${pose.id}, total=${total.toStringAsFixed(3)}, '
      'outfit=${outfit.toStringAsFixed(2)}, occasion=${occasion.toStringAsFixed(2)}, '
      'body=${body.toStringAsFixed(2)}, pref=${preference.toStringAsFixed(2)})';
}

/// 场合串中命中的关键词（中文**包含**匹配，与推荐引擎的口径一致）。
///
/// 例：`'通勤'` → `{'通勤'}`；`'周末约会'` → `{'约会'}`；`''` → 空集。
List<String> matchedOccasionKeys(String occasion) {
  if (occasion.isEmpty) return const <String>[];
  final Set<String> all = <String>{
    for (final PoseTemplate p in kPoseTemplates) ...p.occasion.keys,
  };
  return <String>[
    for (final String k in all)
      if (occasion.contains(k)) k,
  ];
}

/// 用户档案 → 体型标签（梨型 / 苹果型 / 沙漏型 / 直筒型）；数据不足返回空串。
///
/// 复用 `core/body_shape.dart`，**不新增数据采集**、不存储推断结果。
String bodyShapeKeyFor(UserProfile? profile) {
  if (profile == null) return '';
  return BodyShape.bodyShapeLabel(
    bust: profile.bust,
    waist: profile.waist,
    hip: profile.hip,
  );
}

double _mean(Iterable<double> values) {
  double sum = 0;
  int n = 0;
  for (final double v in values) {
    sum += v;
    n++;
  }
  return n == 0 ? kPoseNeutral : sum / n;
}

/// 对**单个** POSE 打分。
PoseScore scorePose({
  required PoseTemplate pose,
  required Set<String> outfitKeys,
  required String occasion,
  required String bodyShapeKey,
  Map<String, double> preferenceWeights = const <String, double>{},
}) {
  final double outfit = outfitKeys.isEmpty
      ? kPoseNeutral
      : _mean(
          outfitKeys.map((String k) => pose.outfit[k] ?? kPoseNeutral),
        );

  final List<String> oKeys = matchedOccasionKeys(occasion);
  final double occasionScore = oKeys.isEmpty
      ? kPoseNeutral
      : _mean(oKeys.map((String k) => pose.occasion[k] ?? kPoseNeutral));

  final double body = bodyShapeKey.isEmpty
      ? kPoseNeutral
      : (pose.body[bodyShapeKey] ?? kPoseNeutral);

  final double preference =
      preferenceWeights[pose.id] ?? kPoseNeutralPreference;

  return PoseScore(
    pose: pose,
    outfit: outfit,
    occasion: occasionScore,
    body: body,
    preference: preference,
    total: kPoseWeightOutfit * outfit +
        kPoseWeightOccasion * occasionScore +
        kPoseWeightBody * body +
        kPoseWeightPreference * preference,
  );
}

/// 对全部 POSE 打分并**降序排序**（首项即「最适合的 POSE」）。
///
/// - [items]：一套搭配的单品；
/// - [occasion]：场合中文串（空串表示未知 → 场合项取中性分）；
/// - [profile]：用户档案（取三围推导体型；null 或数据不足 → 体形项取中性分）；
/// - [preferenceWeights]：`poseId → 0~1` 的用户偏好权重（见
///   [PosePreferenceLearner]）；缺失键取 [kPoseNeutralPreference]。
///
/// 排序**稳定**：同分时按 [kPoseTemplates] 的声明次序，保证同一输入永远得到
/// 同一结果（可测试、不随机跳动）。
List<PoseScore> rankPoses({
  required Iterable<WardrobeItem> items,
  String occasion = '',
  UserProfile? profile,
  Map<String, double> preferenceWeights = const <String, double>{},
}) {
  final Set<String> keys = OutfitFeatures.of(items).keys;
  final String bodyKey = bodyShapeKeyFor(profile);

  final List<PoseScore> scores = <PoseScore>[
    for (final PoseTemplate p in kPoseTemplates)
      scorePose(
        pose: p,
        outfitKeys: keys,
        occasion: occasion,
        bodyShapeKey: bodyKey,
        preferenceWeights: preferenceWeights,
      ),
  ];

  final Map<String, int> order = <String, int>{
    for (int i = 0; i < kPoseTemplates.length; i++) kPoseTemplates[i].id: i,
  };
  scores.sort((PoseScore a, PoseScore b) {
    final int byTotal = b.total.compareTo(a.total);
    if (byTotal != 0) return byTotal;
    return (order[a.pose.id] ?? 0).compareTo(order[b.pose.id] ?? 0);
  });
  return scores;
}

/// 取**身材匹配度最高**的 POSE（语音「换个显瘦的姿势」用）。
///
/// 同分时按 [kPoseTemplates] 声明次序取先者，保证确定性。
PoseScore? bestSlimmingPose(List<PoseScore> scores) {
  PoseScore? best;
  for (final PoseScore s in scores) {
    if (best == null || s.body > best.body) best = s;
  }
  return best;
}
