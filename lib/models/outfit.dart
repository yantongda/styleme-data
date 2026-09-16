import 'wardrobe_item.dart';

/// 一套搭配中的单品条目。
///
/// [itemId] 为衣橱单品 ID，[item] 为解析后从衣橱匹配到的完整单品
/// （供 UI 展示缩略图 / 名称 / 属性）；校验失败时 [item] 为 null。
class OutfitItem {
  final String itemId;
  final WardrobeItem? item;

  const OutfitItem({required this.itemId, this.item});

  /// 展示用缩略图路径（缺失回退 null，UI 显示占位）。
  String? get thumbPath {
    final WardrobeItem? it = item;
    if (it == null) return null;
    if (it.thumbPath.isNotEmpty) return it.thumbPath;
    if (it.imagePath.isNotEmpty) return it.imagePath;
    return null;
  }
}

/// 备选方案：LLM 为同一套搭配给出的替换思路（如换件外套、换色系）。
///
/// 对应 LLM 输出 JSON 中 `outfits[].alternatives[]`：
/// ```json
/// {"items": ["id4","id2"], "reason": "换成深色更正式"}
/// ```
class OutfitAlternative {
  /// 备选组合中的单品（已按衣橱校验，非法 ID 在解析阶段被丢弃）。
  final List<OutfitItem> items;

  /// 备选理由（一句话；LLM 未给出时为空串）。
  final String reason;

  const OutfitAlternative({required this.items, this.reason = ''});

  /// 是否为空（无有效单品）——UI 据此隐藏备选区块。
  bool get isEmpty => items.isEmpty;

  /// 仅含有效单品（item != null）的条目，供 UI 直接使用。
  List<OutfitItem> get validItems =>
      items.where((OutfitItem e) => e.item != null).toList();
}

/// 一套搭配推荐。
///
/// 由推荐引擎（规则过滤 + 本地 LLM）产出，对应 LLM 输出 JSON：
/// ```json
/// {
///   "items": ["id1","id2","id3"],
///   "reason": "...",
///   "voice_text": "...",
///   "alternatives": [{"items": ["id4","id2"], "reason": "..."}]
/// }
/// ```
class Outfit {
  /// 组合唯一 ID（UUID，供「换一套」与详情跳转区分）。
  final String id;

  /// 组合中的单品（已按衣橱校验）。
  final List<OutfitItem> items;

  /// 推荐理由（一句话）。
  final String reason;

  /// 语音播报文本（不超过 50 字）。
  final String voiceText;

  /// 备选方案（0~2 条；规则降级路径为空）。
  final List<OutfitAlternative> alternatives;

  const Outfit({
    required this.id,
    required this.items,
    required this.reason,
    required this.voiceText,
    this.alternatives = const <OutfitAlternative>[],
  });

  /// 仅含有效单品（item != null）的条目，供 UI 直接使用。
  List<OutfitItem> get validItems =>
      items.where((OutfitItem e) => e.item != null).toList();

  /// 非空备选方案（供 UI 展示「换一种思路」）。
  List<OutfitAlternative> get validAlternatives =>
      alternatives.where((OutfitAlternative a) => !a.isEmpty).toList();
}
