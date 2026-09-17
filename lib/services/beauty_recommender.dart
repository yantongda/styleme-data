import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;

/// 美妆品类（与知识库 `kind` 字段对应）。
enum MakeupKind {
  /// 唇妆。
  lip,

  /// 颊妆（腮红）。
  blush,

  /// 眼妆（眼影）。
  eye;

  /// 中文展示名。
  String get label => switch (this) {
        MakeupKind.lip => '唇妆',
        MakeupKind.blush => '颊妆',
        MakeupKind.eye => '眼妆',
      };

  /// 图标语义码（UI 自行映射 Material icon）。
  String get iconCode => switch (this) {
        MakeupKind.lip => 'lip',
        MakeupKind.blush => 'blush',
        MakeupKind.eye => 'eye',
      };

  static MakeupKind fromName(String name) => MakeupKind.values
      .firstWhere((MakeupKind k) => k.name == name, orElse: () => MakeupKind.lip);
}

/// 一条美妆色系知识（来自内置资产，零网络）。
class MakeupIdeaEntry {
  final MakeupKind kind;
  final String key;
  final String label;

  /// 参考色（#RRGGBB，UI 色卡用）。
  final String hex;

  /// 一句话说明。
  final String desc;

  /// 肤色 → 适配度（cool / neutral / warm）。
  final Map<String, double> skinTone;

  /// 场合 → 适配度（通勤/正式/约会/日常/聚会/运动/旅行/居家）。
  final Map<String, double> occasion;

  /// 服装色相家族冲突表（服装主色命中时大幅降权）。
  final List<String> avoidFamilies;

  const MakeupIdeaEntry({
    required this.kind,
    required this.key,
    required this.label,
    required this.hex,
    required this.desc,
    required this.skinTone,
    required this.occasion,
    required this.avoidFamilies,
  });

  factory MakeupIdeaEntry.fromJson(Map<String, Object?> json) {
    Map<String, double> scores(String key) {
      final Map<Object?, Object?> raw =
          (json[key] as Map<Object?, Object?>?) ?? const <Object?, Object?>{};
      return <String, double>{
        for (final MapEntry<Object?, Object?> e in raw.entries)
          (e.key as String?) ?? '': (e.value as num?)?.toDouble() ?? 0.0,
      };
    }

    return MakeupIdeaEntry(
      kind: MakeupKind.fromName((json['kind'] as String?) ?? 'lip'),
      key: (json['key'] as String?) ?? '',
      label: (json['label'] as String?) ?? '',
      hex: (json['hex'] as String?) ?? '#888888',
      desc: (json['desc'] as String?) ?? '',
      skinTone: scores('skinTone'),
      occasion: scores('occasion'),
      avoidFamilies:
          (json['avoidFamilies'] as List<Object?>?)?.cast<String>() ??
              const <String>[],
    );
  }
}

/// 美妆知识库数据（`assets/beauty/beauty_knowledge.json` 的映射）。
class BeautyKnowledgeData {
  final int version;
  final List<MakeupIdeaEntry> products;

  const BeautyKnowledgeData({
    required this.version,
    required this.products,
  });

  factory BeautyKnowledgeData.fromJson(Map<String, Object?> json) {
    return BeautyKnowledgeData(
      version: (json['version'] as num?)?.toInt() ?? 0,
      products: (json['products'] as List<Object?>? ?? const <Object?>[])
          .whereType<Map<Object?, Object?>>()
          .map((Map<Object?, Object?> e) =>
              MakeupIdeaEntry.fromJson(e.cast<String, Object?>()))
          .toList(),
    );
  }

  static const BeautyKnowledgeData empty =
      BeautyKnowledgeData(version: 0, products: <MakeupIdeaEntry>[]);
}

/// 一条美妆推荐（含综合分与推荐理由）。
class MakeupRecommendation {
  final MakeupIdeaEntry entry;

  /// 综合分（肤色 × 场合，撞色已降权，0~1）。
  final double score;

  /// 推荐理由（中文短句）。
  final String reason;

  const MakeupRecommendation({
    required this.entry,
    required this.score,
    required this.reason,
  });
}

/// 解析 #RRGGBB → 服装色相家族码（纯函数，可单测）。
///
/// 家族：red / pink / orange / brown / yellow / green / blue / purple /
/// neutral（黑白灰与低饱和）。解析失败返回 neutral。
/// 红-粉边界：红区（hue≥345 或 <15）且高亮度判 pink，其余判 red。
String colorFamilyOfHex(String hex) {
  final String cleaned = hex.replaceFirst('#', '').trim();
  if (cleaned.length < 6) return 'neutral';
  final int? v = int.tryParse(cleaned.substring(0, 6), radix: 16);
  if (v == null) return 'neutral';
  final double r = ((v >> 16) & 0xFF) / 255;
  final double g = ((v >> 8) & 0xFF) / 255;
  final double b = (v & 0xFF) / 255;
  final double mx = math.max(r, math.max(g, b));
  final double mn = math.min(r, math.min(g, b));
  final double l = (mx + mn) / 2;
  final double d = mx - mn;
  if (d < 0.08) return 'neutral'; // 黑白灰
  final double sat = d / (1 - (2 * l - 1).abs());
  if (sat < 0.15) return 'neutral';
  double hue;
  if (mx == r) {
    hue = 60 * (((g - b) / d) % 6);
  } else if (mx == g) {
    hue = 60 * ((b - r) / d + 2);
  } else {
    hue = 60 * ((r - g) / d + 4);
  }
  if (hue < 0) hue += 360;

  if (hue >= 345 || hue < 15) return l >= 0.65 ? 'pink' : 'red';
  if (hue < 45) return l < 0.45 ? 'brown' : 'orange';
  if (hue < 70) return 'yellow';
  if (hue < 165) return 'green';
  if (hue < 255) return 'blue';
  if (hue < 320) return 'purple';
  return 'pink';
}

/// 美妆推荐结果（按品类分组的 top 列表）。
class BeautyAdvice {
  final Map<MakeupKind, List<MakeupRecommendation>> byKind;

  const BeautyAdvice({required this.byKind});

  /// 某品类的推荐（无则空列表）。
  List<MakeupRecommendation> of(MakeupKind kind) => byKind[kind] ?? const <MakeupRecommendation>[];

  bool get isEmpty => byKind.values.every((List<MakeupRecommendation> e) => e.isEmpty);
}

/// 美妆推荐服务：按肤色 + 场合 + 服装主色给出唇/颊/眼推荐。
///
/// - 数据唯一来源 = `assets/beauty/beauty_knowledge.json`（随包分发，零网络）；
/// - 加载失败降级为空知识库，[recommend] 返回空结果，不阻断 UI；
/// - 打分为纯函数（[scoreEntry]），可单测。
class BeautyRecommender {
  BeautyRecommender._();

  static final BeautyRecommender instance = BeautyRecommender._();

  static const String kAssetPath = 'assets/beauty/beauty_knowledge.json';

  BeautyKnowledgeData _data = BeautyKnowledgeData.empty;
  Future<void>? _loading;

  bool get isLoaded => _loading != null;
  BeautyKnowledgeData get data => _data;

  /// 确保知识库已加载（幂等）。
  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final String raw = await rootBundle.loadString(kAssetPath);
      _data = parse(raw);
    } catch (e) {
      debugPrint('美妆知识库加载失败，推荐将返回空：$e');
      _data = BeautyKnowledgeData.empty;
    }
  }

  /// 解析知识库 JSON（自捕获异常，坏数据返回 empty）。
  static BeautyKnowledgeData parse(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return BeautyKnowledgeData.empty;
      return BeautyKnowledgeData.fromJson(decoded);
    } catch (e) {
      debugPrint('美妆知识库解析失败：$e');
      return BeautyKnowledgeData.empty;
    }
  }

  /// 单条打分（纯函数）：肤色分 × 场合分，撞色时 ×0.25。
  static (double score, bool clash) scoreEntry(
    MakeupIdeaEntry e, {
    required String skinTone,
    required String occasion,
    required Set<String> outfitFamilies,
  }) {
    final double tone = e.skinTone[skinTone] ?? 0.6;
    final double occ = occasion.isEmpty ? 0.8 : (e.occasion[occasion] ?? 0.6);
    final bool clash = outfitFamilies.any(e.avoidFamilies.contains);
    return (tone * occ * (clash ? 0.25 : 1.0), clash);
  }

  /// 生成推荐理由（纯函数）。
  static String reasonFor(
    MakeupIdeaEntry e, {
    required String skinTone,
    required String occasion,
    required bool clash,
  }) {
    final Map<String, String> toneLabel = <String, String>{
      'cool': '冷调',
      'neutral': '中性',
      'warm': '暖调',
    };
    final List<String> parts = <String>[];
    final double tone = e.skinTone[skinTone] ?? 0.6;
    if (tone >= 0.85) {
      parts.add('很衬${toneLabel[skinTone] ?? ''}肤色');
    } else if (tone >= 0.7) {
      parts.add('适合${toneLabel[skinTone] ?? ''}肤色');
    }
    if (occasion.isNotEmpty) {
      final double occ = e.occasion[occasion] ?? 0.6;
      if (occ >= 0.85) {
        parts.add('$occasion场合首选');
      } else if (occ >= 0.7) {
        parts.add('适合$occasion');
      }
    }
    if (clash) parts.add('与服装色系接近，建议换色或薄涂');
    if (parts.isEmpty) return e.desc;
    return '${parts.join(' · ')}；${e.desc}';
  }

  /// 生成推荐（同步；需先 [ensureLoaded]）。
  ///
  /// [skinTone]：cool / neutral / warm（空则按 neutral 处理）。
  /// [occasion]：场合码（空 = 不按场合加权）。
  /// [outfitHexes]：整套搭配的单品主色（用于撞色规避）。
  /// [topPerKind]：每类最多返回条数。
  BeautyAdvice recommend({
    String skinTone = 'neutral',
    String occasion = '',
    List<String> outfitHexes = const <String>[],
    int topPerKind = 2,
  }) =>
      recommendFrom(
        _data.products,
        skinTone: skinTone,
        occasion: occasion,
        outfitHexes: outfitHexes,
        topPerKind: topPerKind,
      );

  /// 纯函数推荐入口（可单测、可注入任意知识库条目）。
  static BeautyAdvice recommendFrom(
    List<MakeupIdeaEntry> products, {
    String skinTone = 'neutral',
    String occasion = '',
    List<String> outfitHexes = const <String>[],
    int topPerKind = 2,
  }) {
    final Set<String> families = <String>{
      for (final String h in outfitHexes) colorFamilyOfHex(h),
    }..remove('neutral'); // 黑白灰服装不参与撞色判定。

    final Map<MakeupKind, List<MakeupRecommendation>> out =
        <MakeupKind, List<MakeupRecommendation>>{};
    for (final MakeupKind kind in MakeupKind.values) {
      final List<(MakeupRecommendation, double)> scored =
          <(MakeupRecommendation, double)>[];
      for (final MakeupIdeaEntry e in products) {
        if (e.kind != kind) continue;
        final (double score, bool clash) = scoreEntry(
          e,
          skinTone: skinTone,
          occasion: occasion,
          outfitFamilies: families,
        );
        if (score < 0.3) continue; // 过低的（强撞色/场合错位）不出现在推荐里。
        scored.add((
          MakeupRecommendation(
            entry: e,
            score: score,
            reason: reasonFor(
              e,
              skinTone: skinTone,
              occasion: occasion,
              clash: clash,
            ),
          ),
          score,
        ));
      }
      scored.sort((a, b) => b.$2.compareTo(a.$2));
      out[kind] =
          scored.take(topPerKind).map(((MakeupRecommendation, double) e) => e.$1).toList();
    }
    return BeautyAdvice(byKind: out);
  }
}
