import 'trend_download_service.dart';

/// 趋势灵感条目（供衣橱空态展示的「穿搭灵感」卡片内容）。
class TrendInspiration {
  /// 源标签（如「每周流行趋势」「季节趋势」）。
  final String sourceLabel;

  /// 趋势标题（如「奶油白 × 牛仔蓝」）。
  final String title;

  /// 趋势摘要（一句话穿搭建议）。
  final String summary;

  /// 风格/颜色标签。
  final List<String> tags;

  /// 适用季节。
  final String season;

  const TrendInspiration({
    required this.sourceLabel,
    required this.title,
    required this.summary,
    required this.tags,
    required this.season,
  });
}

/// 趋势灵感服务：把已下载的公开趋势数据转成「穿搭灵感」卡片内容。
///
/// **隐私边界（重要）**：
/// - 本服务**只读本地已下载**的趋势（[TrendDownloadService.loadLocal]），
///   本身零网络请求；
/// - 趋势数据来源：用户在设置页**显式开启**「趋势数据」后，才由
///   [TrendDownloadService] 从公开源 GET 下载（不携带任何用户信息）；
/// - 未开启 / 未下载时 [buildInspirations] 返回空列表，调用方据此展示
///   「开启趋势推荐」引导，而非发起任何请求。
class TrendInspirationService {
  TrendInspirationService._();

  static final TrendInspirationService instance = TrendInspirationService._();

  /// 当前季节（按月份：3-5 春 / 6-8 夏 / 9-11 秋 / 12-2 冬）。
  ///
  /// [month] 仅测试注入（1-12）；缺省取系统当前月份。
  static String currentSeason([int? month]) {
    final int m = month ?? DateTime.now().month;
    if (m >= 3 && m <= 5) return '春';
    if (m >= 6 && m <= 8) return '夏';
    if (m >= 9 && m <= 11) return '秋';
    return '冬';
  }

  /// 是否已开启趋势数据（决定是否允许联网下载）。
  Future<bool> isEnabled() => TrendDownloadService.instance.isEnabled();

  /// 生成趋势灵感：读本地已下载趋势，当前季节匹配的排前面。
  ///
  /// 返回 [limit] 条以内的灵感卡片内容；未开启 / 未下载返回空列表。
  Future<List<TrendInspiration>> buildInspirations({int limit = 3}) async {
    final TrendDownloadService svc = TrendDownloadService.instance;
    await svc.ensureLoaded();
    // 源 key → 中文标签。
    final Map<String, String> labels = <String, String>{
      for (final TrendSource s in svc.sources) s.key: s.label,
    };
    final String season = currentSeason();

    final List<TrendInspiration> all = <TrendInspiration>[];
    for (final (String key, List<TrendItem> items) in await svc.loadLocal()) {
      for (final TrendItem it in items) {
        if (it.title.isEmpty && it.summary.isEmpty) continue;
        all.add(TrendInspiration(
          sourceLabel: labels[key] ?? key,
          title: it.title,
          summary: it.summary,
          tags: it.tags,
          season: it.season,
        ));
      }
    }

    // 当前季节匹配的排前面，保证「今天穿什么」场景下优先看到当季灵感。
    all.sort((TrendInspiration a, TrendInspiration b) {
      final bool as = a.season.contains(season);
      final bool bs = b.season.contains(season);
      if (as != bs) return as ? -1 : 1;
      return 0;
    });
    return all.take(limit).toList();
  }
}
