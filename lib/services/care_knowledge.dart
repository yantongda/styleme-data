import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;

/// 单条材质的护理知识（全部文案来自内置资产，零网络）。
class CareMaterialEntry {
  /// 稳定标识（英文蛇形，如 cotton / silk）。
  final String key;

  /// 中文材质名（展示用）。
  final String label;

  /// 同义词列表（含 [label] 本身），用于匹配单品材质字段。
  final List<String> aliases;

  /// 一句话概述。
  final String summary;

  /// 建议清洗频率。
  final String washFrequency;

  /// 洗涤要点。
  final List<String> wash;

  /// 晾晒要点。
  final List<String> dry;

  /// 熨烫要点。
  final List<String> iron;

  /// 收纳要点。
  final List<String> store;

  /// 注意事项（警示）。
  final List<String> warn;

  const CareMaterialEntry({
    required this.key,
    required this.label,
    required this.aliases,
    required this.summary,
    required this.washFrequency,
    required this.wash,
    required this.dry,
    required this.iron,
    required this.store,
    required this.warn,
  });

  factory CareMaterialEntry.fromJson(Map<String, Object?> json) {
    List<String> list(String key) =>
        (json[key] as List<Object?>?)?.cast<String>() ?? const <String>[];
    return CareMaterialEntry(
      key: (json['key'] as String?) ?? '',
      label: (json['label'] as String?) ?? '',
      aliases: list('aliases'),
      summary: (json['summary'] as String?) ?? '',
      washFrequency: (json['washFrequency'] as String?) ?? '',
      wash: list('wash'),
      dry: list('dry'),
      iron: list('iron'),
      store: list('store'),
      warn: list('warn'),
    );
  }

  /// 单品材质字段是否命中本条：先精确（含同义词），再子串包含
  /// （如「棉麻混纺」可同时命中棉与麻）。
  bool matches(String material) {
    final String m = material.trim();
    if (m.isEmpty) return false;
    for (final String a in aliases) {
      if (a.isEmpty) continue;
      if (m == a || m.contains(a)) return true;
    }
    return false;
  }
}

/// 护理知识库整体数据（`assets/care/care_knowledge.json` 的映射）。
class CareKnowledgeData {
  final int version;

  /// 材质条目（数组顺序即匹配优先级）。
  final List<CareMaterialEntry> materials;

  /// 未识别材质时的通用兜底建议（wash/dry/iron/store/warn 五组）。
  final Map<String, List<String>> general;

  /// 按品类码（top/bottom/outer/shoes/accessory）的补充提示。
  final Map<String, List<String>> categoryTips;

  const CareKnowledgeData({
    required this.version,
    required this.materials,
    required this.general,
    required this.categoryTips,
  });

  factory CareKnowledgeData.fromJson(Map<String, Object?> json) {
    Map<String, List<String>> listMap(String key) {
      final Map<Object?, Object?> raw =
          (json[key] as Map<Object?, Object?>?) ?? const <Object?, Object?>{};
      return <String, List<String>>{
        for (final MapEntry<Object?, Object?> e in raw.entries)
          (e.key as String?) ?? '': (e.value as List<Object?>?)?.cast<String>() ??
              const <String>[],
      };
    }

    return CareKnowledgeData(
      version: (json['version'] as num?)?.toInt() ?? 0,
      materials: (json['materials'] as List<Object?>? ?? const <Object?>[])
          .whereType<Map<Object?, Object?>>()
          .map((Map<Object?, Object?> e) =>
              CareMaterialEntry.fromJson(e.cast<String, Object?>()))
          .toList(),
      general: listMap('general'),
      categoryTips: listMap('categoryTips'),
    );
  }

  /// 空数据（加载失败 / 未加载时的兜底，UI 显示通用建议）。
  static const CareKnowledgeData empty = CareKnowledgeData(
    version: 0,
    materials: <CareMaterialEntry>[],
    general: <String, List<String>>{},
    categoryTips: <String, List<String>>{},
  );
}

/// 针对某单品的护理建议（材质匹配结果 + 兜底 + 品类补充）。
class CareAdvice {
  /// 命中的材质条目（0~n；数组顺序 = 知识库声明顺序）。
  final List<CareMaterialEntry> materials;

  /// 未命中材质时的通用兜底建议（五组）。
  final Map<String, List<String>> generalGroups;

  /// 品类补充提示。
  final List<String> categoryTips;

  const CareAdvice({
    required this.materials,
    required this.generalGroups,
    required this.categoryTips,
  });

  /// 是否精确命中了材质知识。
  bool get matched => materials.isNotEmpty;

  /// 主材质（第一个命中；未命中为 null）。
  CareMaterialEntry? get primary => materials.isEmpty ? null : materials.first;

  /// 标题文案：命中显示材质名（多材质「棉 / 麻」），未命中显示「通用建议」。
  String get headline =>
      matched ? materials.map((CareMaterialEntry e) => e.label).join(' / ') : '通用建议';

  /// 除主材质外的其余命中（混合材质提示用）。
  List<CareMaterialEntry> get secondary =>
      materials.length <= 1 ? const <CareMaterialEntry>[] : materials.sublist(1);
}

/// 护理知识服务：加载内置知识库 + 按单品材质/品类给出建议。
///
/// - 数据唯一来源 = `assets/care/care_knowledge.json`（随包分发，**零网络**）；
/// - 加载失败或解析异常时降级为 [CareKnowledgeData.empty]，UI 走通用建议，
///   绝不阻断单品详情页；
/// - [adviceFor] 为同步纯匹配（先 [ensureLoaded]），逻辑集中在
///   [matchMaterials] 便于单测。
class CareKnowledgeService {
  CareKnowledgeService._();

  static final CareKnowledgeService instance = CareKnowledgeService._();

  /// 知识库资产路径。
  static const String kAssetPath = 'assets/care/care_knowledge.json';

  CareKnowledgeData _data = CareKnowledgeData.empty;
  Future<void>? _loading;

  /// 是否已完成首次加载（含失败降级）。
  bool get isLoaded => _loading != null;

  /// 当前数据（未加载时为 empty）。
  CareKnowledgeData get data => _data;

  /// 确保知识库已加载（幂等；并发调用复用同一 Future）。
  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final String raw = await rootBundle.loadString(kAssetPath);
      _data = parse(raw);
    } catch (e) {
      debugPrint('护理知识库加载失败，降级为通用建议：$e');
      _data = CareKnowledgeData.empty;
    }
  }

  /// 解析知识库 JSON 文本（独立出来便于单测，不依赖 rootBundle）。
  ///
  /// 任何解析异常都降级为 [CareKnowledgeData.empty]（不抛出），
  /// 保证坏数据只会带来「通用建议」而不会打断业务。
  static CareKnowledgeData parse(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return CareKnowledgeData.empty;
      return CareKnowledgeData.fromJson(decoded);
    } catch (e) {
      debugPrint('护理知识库解析失败，降级为通用建议：$e');
      return CareKnowledgeData.empty;
    }
  }

  /// 匹配单品材质 → 命中的材质条目（按知识库声明顺序，纯函数可单测）。
  static List<CareMaterialEntry> matchMaterials(
    List<CareMaterialEntry> materials,
    String material,
  ) {
    final String m = material.trim();
    if (m.isEmpty) return const <CareMaterialEntry>[];
    return <CareMaterialEntry>[
      for (final CareMaterialEntry e in materials)
        if (e.matches(m)) e,
    ];
  }

  /// 取单品的护理建议（同步；调用前需 [ensureLoaded]，未加载时返回通用兜底）。
  CareAdvice adviceFor({String material = '', String category = ''}) {
    final List<CareMaterialEntry> hits =
        matchMaterials(_data.materials, material);
    return CareAdvice(
      materials: hits,
      generalGroups: hits.isEmpty ? _data.general : const <String, List<String>>{},
      categoryTips: _data.categoryTips[category] ?? const <String>[],
    );
  }

  /// 异步便捷入口：确保加载后返回建议（结果按 `material|category` 缓存，
  /// 供 FutureBuilder 每次重建安全复用）。
  Future<CareAdvice> adviceForAsync({
    String material = '',
    String category = '',
  }) async {
    await ensureLoaded();
    final String key = '$material|$category';
    return _adviceCache.putIfAbsent(
      key,
      () => adviceFor(material: material, category: category),
    );
  }

  final Map<String, CareAdvice> _adviceCache = <String, CareAdvice>{};
}
