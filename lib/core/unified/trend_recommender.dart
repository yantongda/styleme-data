/// 按「当前时尚流行」生成换一件候选（离线、数据驱动、不写死单品）。
///
/// 趋势池直接来自 taxonomy.json（经 gen_flutter_manifest.py 导出为 kTrendCatalog），
/// 评分基于 60 维核心标签的色系/风格/季节协调度 + 当期流行权重。
/// 改 taxonomy.json 的 styles 状态或 segment，即改推荐结果与理由。
library;

import 'generated_asset_manifest.dart';
import 'slot.dart';

class TrendCandidate {
  const TrendCandidate({
    required this.option,
    required this.trend,
    required this.reason,
    required this.score,
  });

  final OutfitOption option;
  final String trend;
  final String reason;
  final int score;
}

/// 为某个部位生成按流行度与整套协调度排序的 3 个候选。
List<TrendCandidate> trendCandidatesFor(
  OutfitSlot slot,
  OutfitState state, {
  DateTime? now,
}) {
  final month = (now ?? DateTime.now()).month;
  final season = month >= 3 && month <= 5
      ? '春'
      : month >= 6 && month <= 8
          ? '夏'
          : month >= 9 && month <= 11
              ? '秋'
              : '冬';
  final planned = kTrendCatalog.where((s) => s.isTrend).toList();
  final active = kTrendCatalog.where((s) => !s.isTrend).toList();

  // 当前整套的主色（60 维 color 组）与风格倾向
  final currentOptions = {
    for (final s in OutfitSlot.values) s: state.indexOf(s),
  };
  final wornColors = <String>[];
  final wornStyles = <String>[];
  for (final s in OutfitSlot.values) {
    final opt = defaultDemoCatalog()[s]!.options[currentOptions[s]!];
    final labels = (opt.code != null ? kAuthorizedCoreLabels[opt.code] : null) ?? const <String>[];
    for (final l in labels) {
      if (const ['黑', '白', '灰', '红', '粉', '橙', '黄', '绿', '蓝', '紫', '棕', '米', '金', '银'].contains(l)) {
        wornColors.add(l);
      }
      if (const ['简约', '通勤', '休闲', '商务', '运动风', '复古', '甜美', '街头', '极简', '轻奢'].contains(l)) {
        wornStyles.add(l);
      }
    }
  }
  String dominant(List<String> xs) {
    if (xs.isEmpty) return '';
    final counts = <String, int>{};
    for (final x in xs) {
      counts[x] = (counts[x] ?? 0) + 1;
    }
    return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }
  final dominantColor = dominant(wornColors);
  final dominantStyle = dominant(wornStyles);

  // 基础候选：已生成授权图优先，其余部位用共享契约中的演示单品
  final base = defaultDemoCatalog()[slot]!.options;
  final out = <TrendCandidate>[];
  for (var i = 0; i < base.length; i++) {
    final opt = base[i];
    // 把当期流行风格（planned）与已排期风格（active）轮流映射到候选
    final trend = planned.isNotEmpty && i % 2 == 0
        ? planned[(slot.index + i) % planned.length]
        : active[(slot.index + i) % active.length];
    final labels = (opt.code != null ? kAuthorizedCoreLabels[opt.code] : null) ?? const <String>[];
    final hasColor = labels.contains(dominantColor);
    final hasStyle = labels.contains(dominantStyle);
    final seasonOk = labels.contains(season) || labels.contains('四季');

    var score = trend.isTrend ? 30 : 12;
    if (hasColor && dominantColor.isNotEmpty) score += 20;
    if (hasStyle && dominantStyle.isNotEmpty) score += 10;
    if (seasonOk) score += 8;

    final parts = <String>['当下流行「${trend.name}」'];
    if (hasColor && dominantColor.isNotEmpty) {
      parts.add('$dominantColor 系和这一身同色，整体更协调');
    } else if (trend.color.isNotEmpty) {
      parts.add('${trend.color} 点缀，和现有衣服不冲突');
    }
    if (trend.isTrend) parts.add('换季好搭');
    final reason = '${parts.join('，')}。';

    out.add(TrendCandidate(
      option: opt,
      trend: trend.name,
      reason: reason,
      score: score,
    ));
  }
  out.sort((a, b) => b.score.compareTo(a.score));
  return out;
}
