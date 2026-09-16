import 'dart:convert';

import '../core/body_shape.dart';
import 'outfit.dart';
import 'user_profile.dart';

/// 统一数据协议 —— 手机端与试衣镜共用的唯一数据格式。
///
/// 设计目标（「以试衣镜为基准，手机端迁就适配」）：
/// - 手机端作为「数据生产者」，把用户风格摘要序列化为本协议；
/// - 试衣镜作为「数据消费者」，通过扫码 / 风格码直接消费，**零转换**；
/// - 两端看到的是同一份数据，杜绝字段漂移。
///
/// 对应 JSON 结构（与设计文档 §五 一致）：
/// ```json
/// {
///   "style_profile": {
///     "height": 165,
///     "body_shape": "pear",
///     "skin_tone": "warm",
///     "style_preferences": ["通勤", "极简"],
///     "occasion": "约会"
///   },
///   "wardrobe_summary": {
///     "total_items": 45,
///     "categories": {"top": 15, "bottom": 12, "outer": 8, "shoes": 6, "accessory": 4},
///     "gaps": ["dress", "heels"]
///   },
///   "outfit": {
///     "items": ["item_001", "item_012", "item_023"],
///     "reason": "适合约会",
///     "voice_text": "这套搭配很适合今天的约会"
///   }
/// }
/// ```
///
/// 隐私：全部字段本地生成 / 消费，无网络；导出时仅含摘要（不泄露单品图片
/// 或敏感原始数据）。肤色 / 体型均为枚举码，便于跨端一致。
class StyleProfile {
  /// 用户风格档案摘要（试衣镜镜像模特与推荐匹配所需的最小集合）。
  final StyleProfileSummary profile;

  /// 衣橱摘要（品类计数 + 缺口），供试衣镜展示「你的衣橱概况」。
  final WardrobeSummary summary;

  /// 当前搭配结果（可空：用户尚未生成搭配时仅传档案 + 摘要）。
  final StyleOutfit? outfit;

  const StyleProfile({
    required this.profile,
    required this.summary,
    this.outfit,
  });

  // -------------------- 序列化 --------------------

  /// 序列化为统一 JSON 字符串（两端共享的唯一格式）。
  String toJsonString() => jsonEncode(toJson());

  /// 序列化为 JSON 映射（风格码签名 / 导出用）。
  Map<String, Object?> toJson() {
    final Map<String, Object?> result = <String, Object?>{
      'style_profile': profile.toJson(),
      'wardrobe_summary': summary.toJson(),
    };
    final StyleOutfit? o = outfit;
    if (o != null) result['outfit'] = o.toJson();
    return result;
  }

  /// 由 JSON 字符串解析（容错：损坏数据回退空协议，不抛异常）。
  static StyleProfile fromJsonString(String source) {
    try {
      final dynamic decoded = jsonDecode(source);
      if (decoded is Map<String, dynamic>) {
        return fromJson(decoded);
      }
    } catch (_) {
      // 损坏数据回退空协议。
    }
    return const StyleProfile(
      profile: StyleProfileSummary(),
      summary: WardrobeSummary(),
    );
  }

  /// 由 JSON 映射解析。
  static StyleProfile fromJson(Map<String, dynamic> map) {
    return StyleProfile(
      profile: StyleProfileSummary.fromJson(
        (map['style_profile'] as Map?)?.cast<String, dynamic>() ??
            const <String, dynamic>{},
      ),
      summary: WardrobeSummary.fromJson(
        (map['wardrobe_summary'] as Map?)?.cast<String, dynamic>() ??
            const <String, dynamic>{},
      ),
      outfit: map['outfit'] == null
          ? null
          : StyleOutfit.fromJson(
              (map['outfit'] as Map).cast<String, dynamic>(),
            ),
    );
  }

  /// 由用户档案 + 衣橱 + 可选搭配构建（手机端生产入口）。
  ///
  /// [profile] 为完整 [UserProfile]；[wardrobeCounts] 为品类码→件数；
  /// [outfit] 为当前选中的搭配（可空）。
  static StyleProfile build({
    required UserProfile profile,
    required Map<String, int> wardrobeCounts,
    StyleOutfit? outfit,
  }) {
    return StyleProfile(
      profile: StyleProfileSummary(
        height: profile.height,
        bodyShape: _bodyShapeCode(profile),
        skinTone: profile.skinTone,
        stylePreferences: profile.stylePreferences,
      ),
      summary: WardrobeSummary.fromCounts(wardrobeCounts),
      outfit: outfit,
    );
  }

  /// 由三围推导 body_shape 枚举码（梨型 pear / 苹果型 apple / 沙漏型
  /// hourglass / 直筒型 rectangle）；数据不足返回空串。
  static String _bodyShapeCode(UserProfile profile) {
    final String label = BodyShape.bodyShapeLabel(
      bust: profile.bust,
      waist: profile.waist,
      hip: profile.hip,
    );
    switch (label) {
      case '梨型':
        return 'pear';
      case '苹果型':
        return 'apple';
      case '沙漏型':
        return 'hourglass';
      case '直筒型':
        return 'rectangle';
      default:
        return '';
    }
  }

  @override
  String toString() =>
      'StyleProfile(profile: ${profile.toJson()}, summary: ${summary.toJson()})';
}

/// 用户风格档案摘要。
class StyleProfileSummary {
  final double? height; // 身高 (cm)
  final String bodyShape; // pear / apple / hourglass / rectangle / ''
  final String skinTone; // cool / warm / neutral
  final List<String> stylePreferences; // 风格偏好（中文标签）
  final String occasion; // 当前场合（可空）

  const StyleProfileSummary({
    this.height,
    this.bodyShape = '',
    this.skinTone = 'warm',
    this.stylePreferences = const <String>[],
    this.occasion = '',
  });

  Map<String, Object?> toJson() => <String, Object?>{
        'height': height,
        'body_shape': bodyShape,
        'skin_tone': skinTone,
        'style_preferences': stylePreferences,
        if (occasion.isNotEmpty) 'occasion': occasion,
      };

  static StyleProfileSummary fromJson(Map<String, dynamic> map) {
    return StyleProfileSummary(
      height: (map['height'] as num?)?.toDouble(),
      bodyShape: (map['body_shape'] as String?) ?? '',
      skinTone: (map['skin_tone'] as String?) ?? 'warm',
      stylePreferences: _decodeList(map['style_preferences']),
      occasion: (map['occasion'] as String?) ?? '',
    );
  }
}

/// 衣橱摘要（品类计数 + 缺口）。
class WardrobeSummary {
  final int totalItems;
  final Map<String, int> categories; // 品类码 → 件数
  final List<String> gaps; // 缺口品类码（如 dress / heels）

  const WardrobeSummary({
    this.totalItems = 0,
    this.categories = const <String, int>{},
    this.gaps = const <String>[],
  });

  /// 由品类计数构建，自动累计 totalItems。
  factory WardrobeSummary.fromCounts(Map<String, int> counts) {
    int total = 0;
    for (final int v in counts.values) {
      total += v;
    }
    return WardrobeSummary(
      totalItems: total,
      categories: Map<String, int>.from(counts),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'total_items': totalItems,
        'categories': categories,
        'gaps': gaps,
      };

  static WardrobeSummary fromJson(Map<String, dynamic> map) {
    final Map<String, int> cats = <String, int>{};
    final dynamic raw = map['categories'];
    if (raw is Map) {
      raw.forEach((Object? k, Object? v) {
        if (k is String && v is num) cats[k] = v.toInt();
      });
    }
    return WardrobeSummary(
      totalItems: (map['total_items'] as num?)?.toInt() ?? 0,
      categories: cats,
      gaps: _decodeList(map['gaps']),
    );
  }
}

/// 搭配结果（统一协议中的 outfit 段）。
class StyleOutfit {
  final List<String> items; // 单品 ID 列表
  final String reason; // 推荐理由
  final String voiceText; // 语音播报文本

  const StyleOutfit({
    required this.items,
    this.reason = '',
    this.voiceText = '',
  });

  /// 由 [Outfit] 构建（仅取单品 ID 与理由/语音文本，不携带图片）。
  factory StyleOutfit.fromOutfit(Outfit outfit) {
    return StyleOutfit(
      items: outfit.items.map((OutfitItem e) => e.itemId).toList(),
      reason: outfit.reason,
      voiceText: outfit.voiceText,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'items': items,
        'reason': reason,
        'voice_text': voiceText,
      };

  static StyleOutfit fromJson(Map<String, dynamic> map) {
    return StyleOutfit(
      items: _decodeList(map['items']),
      reason: (map['reason'] as String?) ?? '',
      voiceText: (map['voice_text'] as String?) ?? '',
    );
  }
}

/// 将 JSON 数组解码为字符串列表（容错）。
List<String> _decodeList(Object? value) {
  if (value is List) {
    return value.map((dynamic e) => e.toString()).toList();
  }
  return const <String>[];
}
