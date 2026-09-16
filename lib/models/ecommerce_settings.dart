import 'dart:convert';

import '../core/constants.dart';

/// 电商推荐设置（单行，id = 1）。
///
/// 电商推荐由**一个总开关** [enabled] 统一控制：商品下载、商品推荐、
/// 展示/点击事件记录、匿名上报全部跟随 [enabled]。不设独立匿名统计字段。
///
/// - 开启（enable）：enabled=1，记录 [enabledAt]，开始下载商品、记录事件、上报；
/// - 关闭（disable）：enabled=0，立即停止记录与上报；已记录但未上报的事件
///   保留在本地（用户可选择清除，或重新开启后继续上报）；
/// - [preferredBrands] / [preferredCategories] 为商品偏好（JSON 数组文本存储），
///   关闭后保留，重新开启时按偏好重新下载商品。
class EcommerceSettings {
  /// 固定主键（单用户单行，无账号体系）。
  static const int kRowId = 1;

  /// 总开关：0=关闭，1=开启。控制全部电商行为。
  final int enabled;

  /// 偏好品牌（中文名列表，JSON 文本存储）。
  final List<String> preferredBrands;

  /// 偏好品类（列表，JSON 文本存储）。
  final List<String> preferredCategories;

  /// 设置最近更新时间（ISO8601）。
  final String lastUpdated;

  /// 首次开启时间（ISO8601）；非空表示「已开启过」（用于首次隐私说明）。
  final String enabledAt;

  /// 最近一次匿名上报成功时间（ISO8601）；空表示尚未上报过。
  final String lastReportedAt;

  const EcommerceSettings({
    this.enabled = kEcommerceDisabled,
    this.preferredBrands = const <String>[],
    this.preferredCategories = const <String>[],
    this.lastUpdated = '',
    this.enabledAt = '',
    this.lastReportedAt = '',
  });

  /// 是否开启（全部电商行为的总闸门）。
  bool get isEnabled => enabled == kEcommerceEnabled;

  /// 是否曾经开启过（用于首次开启时展示隐私说明）。
  bool get hasBeenEnabledBefore => enabledAt.isNotEmpty;

  /// 由数据库行映射（缺失字段回退默认值，兼容旧库）。
  factory EcommerceSettings.fromMap(Map<String, Object?> map) {
    return EcommerceSettings(
      enabled: (map['enabled'] as int?) ?? kEcommerceDisabled,
      preferredBrands: _decodeList(map['preferred_brands']),
      preferredCategories: _decodeList(map['preferred_categories']),
      lastUpdated: (map['last_updated'] as String?) ?? '',
      enabledAt: (map['enabled_at'] as String?) ?? '',
      lastReportedAt: (map['last_reported_at'] as String?) ?? '',
    );
  }

  static List<String> _decodeList(Object? raw) {
    if (raw == null) return const <String>[];
    final String s = raw as String;
    if (s.isEmpty) return const <String>[];
    try {
      final List<dynamic> list = jsonDecode(s) as List<dynamic>;
      return list.map((dynamic e) => e.toString()).toList();
    } catch (_) {
      // 历史脏数据兜底：按逗号切分。
      return s.split(',').map((String e) => e.trim()).toList();
    }
  }

  /// 转换为数据库行（id 固定为 [kRowId]）。
  Map<String, Object?> toMap() => <String, Object?>{
        'id': kRowId,
        'enabled': enabled,
        'preferred_brands': jsonEncode(preferredBrands),
        'preferred_categories': jsonEncode(preferredCategories),
        'last_updated': lastUpdated,
        'enabled_at': enabledAt,
        'last_reported_at': lastReportedAt,
      };

  EcommerceSettings copyWith({
    int? enabled,
    List<String>? preferredBrands,
    List<String>? preferredCategories,
    String? lastUpdated,
    String? enabledAt,
    String? lastReportedAt,
  }) {
    return EcommerceSettings(
      enabled: enabled ?? this.enabled,
      preferredBrands: preferredBrands ?? this.preferredBrands,
      preferredCategories: preferredCategories ?? this.preferredCategories,
      lastUpdated: lastUpdated ?? this.lastUpdated,
      enabledAt: enabledAt ?? this.enabledAt,
      lastReportedAt: lastReportedAt ?? this.lastReportedAt,
    );
  }
}
