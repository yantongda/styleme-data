import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'constants.dart';

/// 衣橱录入预置标签库 + 离线语音解析器。
///
/// 设计目标（AI 识别就位前的「标签兜底系统」）：
/// - 用户通过预置标签 + 自定义标签快速录入衣物，无需等待模型；
/// - 同时沉淀结构化标签数据，为未来 AI 微调 / 识别结果回填预留字段。
///
/// 数据**双来源**：
/// 1) `assets/preset_tags.json`（随包发布，权威可读副本，见 [kAssetPath]）；
/// 2) 内置常量 [_kBuiltInGroups]（离线 / 单元测试兜底，与 JSON 保持一致）。
/// [load] 优先从 bundle 读取，失败（如测试环境无 AssetBundle）回退内置，
/// 保证解析逻辑在任何环境都可离线运行、无网络请求。
///
/// 语音录入：调用 [parseTranscript] 将识别文本（如「蓝色牛仔外套，休闲风」）
/// 匹配到各维度预置标签；无法匹配的片段回填为自定义标签，绝不丢弃信息。
class PresetTags {
  PresetTags._();

  /// Bundle 资源路径（需在 pubspec 的 flutter.assets 中声明）。
  static const String kAssetPath = 'assets/preset_tags.json';

  /// 测试可注入自定义 AssetBundle，避免依赖 rootBundle 加载。
  static AssetBundle? assetBundleOverride;

  /// 当前生效的分组（默认内置，[load] 成功后替换为 bundle 内容）。
  static List<PresetTagGroup> _groups = _kBuiltInGroups;

  /// 全部分组（按顺序：品类 / 风格 / 颜色 / 材质）。
  static List<PresetTagGroup> get groups => List<PresetTagGroup>.unmodifiable(_groups);

  /// 按 key 取分组（未知 key 返回 null）。
  static PresetTagGroup? group(String key) =>
      _groups.where((PresetTagGroup g) => g.key == key).firstOrNull;

  static PresetTagGroup get category => group('category')!;
  static PresetTagGroup get style => group('style')!;
  static PresetTagGroup get color => group('color')!;
  static PresetTagGroup get material => group('material')!;

  /// 加载 bundle 中的标签库；失败回退内置常量（不抛异常）。
  static Future<void> load() async {
    try {
      final AssetBundle bundle = assetBundleOverride ?? rootBundle;
      final String raw = await bundle.loadString(kAssetPath);
      final Map<String, Object?> decoded = jsonDecode(raw) as Map<String, Object?>;
      final Map<String, Object?> groupsJson =
          (decoded['groups'] as Map<String, Object?>?) ?? <String, Object?>{};
      final List<PresetTagGroup> parsed = <PresetTagGroup>[];
      for (final MapEntry<String, Object?> e in groupsJson.entries) {
        final Map<String, Object?> g =
            e.value as Map<String, Object?>;
        parsed.add(PresetTagGroup(
          e.key,
          (g['label'] as String?) ?? e.key,
          (g['tags'] as List<dynamic>? ?? <dynamic>[])
              .map((dynamic t) => t as String)
              .toList(),
        ));
      }
      if (parsed.isNotEmpty) _groups = parsed;
    } catch (_) {
      // 资源缺失 / 解析失败：回退内置常量，保证功能可用。
      _groups = _kBuiltInGroups;
    }
  }

  /// 颜色标签 → 十六进制色值（复用全局色板 [kColorMap]，未知回退灰色）。
  static String colorHex(String colorTag) =>
      kColorMap[colorTag] ?? '#9E9E9E';

  /// 反查：由既有分类体系 (broad, sub) 还原为预置品类标签（用于编辑回填）。
  /// 无对应预置标签时返回 null（如自定义子分类）。
  static String? categoryTagFor(String broad, String sub) {
    for (final MapEntry<String, CategoryMapping> e
        in kCategoryToCode.entries) {
      if (e.value.broad == broad &&
          (e.value.sub == sub || e.key == sub)) {
        return e.key;
      }
    }
    return null;
  }

  /// 真实材质集合（可落入 [WardrobeItem.material]）；其余（薄款/厚款/春秋款）
  /// 属于「厚度 / 季节」属性，不写入 material，归入自定义标签。
  static const Set<String> kRealMaterials = <String>{
    '棉', '麻', '丝绸', '羊毛', '牛仔', '皮革', '雪纺',
  };

  /// 品类标签 → (broad 分类码, subcategory 码 / 中文名)。
  ///
  /// broad 映射到既有 5 类（top/bottom/outer/shoes/accessory），subcategory
  /// 优先用既有枚举码（如 tshirt），无对应码的用中文名（如「连衣裙」，
  /// [subcategoryLabel] 对未知码原样返回，展示无误）。
  static const Map<String, CategoryMapping> kCategoryToCode =
      <String, CategoryMapping>{
    'T恤': CategoryMapping('top', 'tshirt'),
    '衬衫': CategoryMapping('top', 'shirt'),
    '针织衫': CategoryMapping('top', 'sweater'),
    '卫衣': CategoryMapping('top', 'hoodie'),
    '外套': CategoryMapping('outer', 'jacket'),
    '风衣': CategoryMapping('outer', 'windbreaker'),
    '棉服': CategoryMapping('outer', 'down'),
    '牛仔裤': CategoryMapping('bottom', 'jeans'),
    '休闲裤': CategoryMapping('bottom', 'trousers'),
    '短裤': CategoryMapping('bottom', 'shorts'),
    '半身裙': CategoryMapping('bottom', 'skirt'),
    '连衣裙': CategoryMapping('top', '连衣裙'),
    '运动鞋': CategoryMapping('shoes', 'sneakers'),
    '皮鞋': CategoryMapping('shoes', 'leather'),
    '靴子': CategoryMapping('shoes', 'boots'),
    '凉鞋': CategoryMapping('shoes', 'sandals'),
    '配饰': CategoryMapping('accessory', '配饰'),
  };

  /// 将语音识别文本解析为结构化标签（离线、确定性、无 LLM）。
  ///
  /// 解析顺序：颜色 → 材质 → 风格 → 品类（各取最长匹配为主，其余补入
  /// 自定义标签）；随后剔除所有已匹配片段与常见语气/量词填充词，剩余有效
  /// 片段（长度 ≥ 2）作为自定义标签。
  ///
  /// 示例：「这件是蓝色牛仔外套，休闲风」
  /// → 颜色=蓝色(hex)、材质=牛仔、品类=外套(outer/jacket)、风格=[休闲]、
  ///   自定义=[]（填充词与「风」后缀已被剔除）。
  static ParsedTags parseTranscript(String transcript) {
    final String text = transcript.trim();
    final List<String> custom = <String>[];

    // 1) 颜色：匹配所有命中的颜色标签，最长为主色，其余补自定义。
    final List<String> matchedColors = _matchAll(color.tags, text);
    String? primaryColor;
    String? primaryColorHex;
    if (matchedColors.isNotEmpty) {
      primaryColor = matchedColors.first;
      primaryColorHex = colorHex(primaryColor);
      for (int i = 1; i < matchedColors.length; i++) {
        custom.add(matchedColors[i]);
      }
    }

    // 2) 材质：拆分真实材质与「厚度/季节」属性（薄款/厚款/春秋款）。
    final List<String> matchedMaterials = _matchAll(material.tags, text);
    final List<String> realMaterials = <String>[];
    for (final String m in matchedMaterials) {
      if (kRealMaterials.contains(m)) {
        realMaterials.add(m);
      } else {
        custom.add(m); // 薄款/厚款/春秋款 → 自定义
      }
    }
    final String? primaryMaterial =
        realMaterials.isNotEmpty ? realMaterials.first : null;
    final List<String> materialExtras =
        realMaterials.length > 1 ? realMaterials.sublist(1) : <String>[];
    custom.addAll(materialExtras);

    // 3) 风格：可多选。
    final List<String> matchedStyles = _matchAll(style.tags, text);

    // 4) 品类：最长为主，映射到 broad + subcategory；其余补自定义。
    final List<String> matchedCategories = _matchAll(category.tags, text);
    String? categoryBroad;
    String? subcategory;
    String? categoryTag;
    if (matchedCategories.isNotEmpty) {
      categoryTag = matchedCategories.first;
      final CategoryMapping? map = kCategoryToCode[categoryTag];
      categoryBroad = map?.broad;
      subcategory = map?.sub;
      for (int i = 1; i < matchedCategories.length; i++) {
        custom.add(matchedCategories[i]);
      }
    }

    // 5) 未匹配片段：剔除已匹配标签 + 填充词，剩余有效片段 → 自定义。
    String remainder = text;
    // 先剔除所有已匹配标签（按长度降序，避免短词误删长词子串）。
    final List<String> allMatched = <String>[
      ...matchedColors,
      ...matchedMaterials,
      ...matchedStyles,
      ...matchedCategories,
    ]..sort((String a, String b) => b.length.compareTo(a.length));
    for (final String tag in allMatched) {
      remainder = remainder.replaceAll(tag, '');
    }
    // 剔除常见填充词 / 量词 / 标点（长词优先）。
    for (final String filler in _kFillers) {
      remainder = remainder.replaceAll(filler, '');
    }
    remainder = remainder.replaceAll(RegExp(r'[\s,，。、！!？?；;：:""''（）()【】]'), '');
    // 过滤掉长度 < 2 的残留（多为单字噪声，如「风」后缀）。
    if (remainder.isNotEmpty && remainder.length >= 2) {
      custom.add(remainder);
    }

    // 去重保序。
    final List<String> deduped = <String>[];
    for (final String t in custom) {
      if (!deduped.contains(t)) deduped.add(t);
    }

    return ParsedTags(
      color: primaryColor,
      colorHex: primaryColorHex,
      material: primaryMaterial,
      styles: matchedStyles,
      categoryBroad: categoryBroad,
      subcategory: subcategory,
      categoryTag: categoryTag,
      customTags: deduped,
    );
  }

  /// 返回 [source] 中所有被 [tags] 包含的标签（按长度降序，便于取主）。
  static List<String> _matchAll(List<String> tags, String source) {
    final List<String> hits = <String>[];
    // 按长度降序匹配，保证「牛仔蓝」先于「牛仔」「蓝」被命中。
    final List<String> sorted = List<String>.from(tags)
      ..sort((String a, String b) => b.length.compareTo(a.length));
    for (final String tag in sorted) {
      if (source.contains(tag)) hits.add(tag);
    }
    return hits;
  }

  /// 内置标签库（与 assets/preset_tags.json 保持一致；资源缺失时兜底）。
  static const List<PresetTagGroup> _kBuiltInGroups = <PresetTagGroup>[
    PresetTagGroup('category', '品类', <String>[
      'T恤', '衬衫', '针织衫', '卫衣', '外套', '风衣', '棉服',
      '牛仔裤', '休闲裤', '短裤', '半身裙', '连衣裙',
      '运动鞋', '皮鞋', '靴子', '凉鞋', '配饰',
    ]),
    PresetTagGroup('style', '风格', <String>[
      '通勤', '约会', '运动', '居家', '度假', '街头', '极简',
      '复古', '休闲',
    ]),
    PresetTagGroup('color', '颜色', <String>[
      '黑色', '白色', '灰色', '红色', '蓝色', '绿色', '黄色',
      '粉色', '紫色', '卡其', '牛仔蓝',
    ]),
    PresetTagGroup('material', '材质/季节', <String>[
      '棉', '麻', '丝绸', '羊毛', '牛仔', '皮革', '雪纺',
      '薄款', '厚款', '春秋款',
    ]),
  ];

  /// 语音解析时剔除的常见填充词 / 量词（长词优先）。
  static const List<String> _kFillers = <String>[
    '这件', '这是', '那件', '这个是', '这个是', '一件', '条', '双', '顶', '只',
    '个', '的', '是', '我', '你', '他', '有', '叫', '了', '也', '还', '比较',
    '有点', '很', '太', '稍微', '一下', '然后', '还有', '以及', '和', '与',
    '风', '款', '型', '式', '颜色', '材质', '风格', '品类', '衣服', '衣物',
  ];
}

/// 单个标签分组（维度）。
class PresetTagGroup {
  const PresetTagGroup(this.key, this.label, this.tags);

  /// 维度键：category / style / color / material。
  final String key;

  /// 中文维度名（展示用）。
  final String label;

  /// 该维度下的预置标签（中文）。
  final List<String> tags;
}

/// 品类标签 → 既有分类体系映射。
class CategoryMapping {
  const CategoryMapping(this.broad, this.sub);

  /// 大分类码（top/bottom/outer/shoes/accessory）。
  final String broad;

  /// 子分类码或中文名（有枚举码优先，否则中文）。
  final String sub;
}

/// 语音解析结果（离线、确定性）。
class ParsedTags {
  const ParsedTags({
    this.color,
    this.colorHex,
    this.material,
    this.styles = const <String>[],
    this.categoryBroad,
    this.subcategory,
    this.categoryTag,
    this.customTags = const <String>[],
  });

  final String? color;
  final String? colorHex;
  final String? material;
  final List<String> styles;
  final String? categoryBroad;
  final String? subcategory;
  final String? categoryTag;
  final List<String> customTags;

  /// 是否解析到任何有效标签。
  bool get isEmpty =>
      color == null &&
      material == null &&
      styles.isEmpty &&
      categoryBroad == null &&
      customTags.isEmpty;
}
