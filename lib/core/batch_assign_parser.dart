import '../core/constants.dart';
import '../models/storage_furniture.dart';
import '../models/wardrobe_item.dart';

/// 批量归位解析结果：把一个分句中的「分区 ↔ 衣物关键词」落成具体分配。
class BatchAssignment {
  /// 目标分区 id。
  final String zoneId;

  /// 目标分区名（播报用）。
  final String zoneName;

  /// 解析出的衣物关键词（播报用；泛指词「衣服」等原样返回）。
  final String keyword;

  /// 匹配到的单品 id 列表。
  final List<String> itemIds;

  const BatchAssignment({
    required this.zoneId,
    required this.zoneName,
    required this.keyword,
    required this.itemIds,
  });
}

/// 批量归位语句解析（**纯函数、零网络、可单测**）。
///
/// 支持「一键更新位置」流程中的批量指派语句（按标点切分后逐句解析）：
/// - 分区在前：`A区挂杆都是衬衫`、`B区第2层是裤子`；
/// - 衣物在前：`鞋子都在鞋柜第2层`（家具名 / 分区类型词自动剔除）；
/// - 泛指词：`衣服都在A区` / `全部放B区` → 匹配全部在柜单品。
///
/// 解析规则：
/// 1. 按 `，,。；;和还有` 切分（「和/还有」连接的并列句各自成句）；
/// 2. 每句找出**最长**命中的分区名（去歧义：同时出现「B区第2层」时
///    优先更具体的「第2层」式长名），分区名从句中剔除；
/// 3. 剩余部分剔除功能词（是/都/在/放/挂…）与家具名 / 分区类型词后
///    作为衣物关键词，按「名称 / 子分类标签 / 颜色」包含匹配；
/// 4. 已被前面分句分配的单品不重复分配；无命中分区或关键词为空则跳过。
List<BatchAssignment> parseBatchAssignments({
  required String text,
  required List<StorageZone> zones,
  required List<WardrobeItem> items,
  String furnitureName = '',
}) {
  final List<BatchAssignment> out = <BatchAssignment>[];
  if (text.trim().isEmpty || zones.isEmpty || items.isEmpty) return out;

  final Set<String> usedItemIds = <String>{};
  for (final String rawClause in splitClauses(text)) {
    final String clause = _normalize(rawClause);
    if (clause.isEmpty) continue;

    // 1) 找最长命中的分区名（并记录全部命中名，供剔除）。
    String? bestZoneName;
    int bestLen = 0;
    final List<String> allMentioned = <String>[];
    for (final StorageZone z in zones) {
      final String name = _normalize(z.zoneName);
      if (name.isEmpty) continue;
      if (clause.contains(name)) {
        allMentioned.add(name);
        if (name.length > bestLen) {
          bestLen = name.length;
          bestZoneName = name;
        }
      }
    }
    if (bestZoneName == null) continue;
    final StorageZone zone = zones.firstWhere(
      (StorageZone z) => _normalize(z.zoneName) == bestZoneName,
    );

    // 2) 剩余部分 → 衣物关键词。
    String rest = clause;
    for (final String name in allMentioned) {
      rest = rest.replaceAll(name, ' ');
    }
    rest = _stripFillerWords(rest, furnitureName);

    // 3) 关键词匹配单品（已被前面分句占用的不重复分配）。
    final bool generic = _kGenericKeywords.contains(rest);
    final List<String> matched = <String>[];
    if (rest.isEmpty || generic) {
      // 泛指 / 只点了分区：把当前未分配的在柜单品全部归入。
      for (final WardrobeItem it in items) {
        if (!usedItemIds.contains(it.id)) matched.add(it.id);
      }
    } else {
      for (final WardrobeItem it in items) {
        if (usedItemIds.contains(it.id)) continue;
        if (_itemMatchesKeyword(it, rest)) matched.add(it.id);
      }
    }
    if (matched.isEmpty) continue;
    usedItemIds.addAll(matched);
    out.add(
      BatchAssignment(
        zoneId: zone.id,
        zoneName: zone.zoneName,
        keyword: rest.isEmpty ? '全部衣物' : rest,
        itemIds: matched,
      ),
    );
  }
  return out;
}

/// 并列分句切分（逗号 / 句号 / 分号 / 「和」「还有」）。
///
/// 语音「按品类归位」复合指令（如「外衣挂起来，内衣放抽屉」）需先按此拆分，
/// 再对每条子句分别解析与归位，避免只处理首句而丢弃后续品类。
/// 导出为公开函数以便语音处理层（voice_home_screen）复用，避免重复实现。
List<String> splitClauses(String text) {
  return text
      .split(RegExp(r'[，,。；;！!？?\s]|和|还有'))
      .where((String s) => s.isNotEmpty)
      .toList();
}

/// 归一化：去空格、转小写（兼容「A区」/「a区」）。
String _normalize(String s) => s.trim().toLowerCase();

/// 泛指词：命中即把全部未分配单品归入分区。
const Set<String> _kGenericKeywords = <String>{
  '衣服', '衣物', '东西', '全部', '所有', '所有衣服', '全部衣服',
};

/// 功能词 / 位置词 / 分区类型词（从关键词候选中剔除）。
const List<String> _kFillerWords = <String>[
  '都是', '全是', '是', '都在', '全在', '在', '放', '挂', '摆', '放', '收',
  '进', '到', '了', '把', '全部', '都', '里', '里面', '中', '上', '下',
  '的', '吧', '呢', '呀', '啊', '嘛', '归位', '整理', '一起', '统一',
  // 分区类型词（「挂杆」「层板」等属于分区描述而非衣物）。
  '挂杆', '层板', '抽屉', '挂区', '格', '层', '杆', '板',
];

/// 剔除功能词与家具名，得到衣物关键词。
String _stripFillerWords(String text, String furnitureName) {
  String s = text;
  if (furnitureName.isNotEmpty) {
    s = s.replaceAll(_normalize(furnitureName), ' ');
  }
  // 长词优先替换，避免「都是」被「是」拆碎。
  final List<String> fillers = <String>[..._kFillerWords]..sort(
      (String a, String b) => b.length.compareTo(a.length),
    );
  for (final String w in fillers) {
    s = s.replaceAll(w, ' ');
  }
  return _normalize(s);
}

/// 单品匹配：名称 / 子分类中文标签 / 颜色 / 自定义标签 包含关键词，
/// 或关键词包含标签（如关键词「鞋子」包含子分类标签「鞋」）。
bool _itemMatchesKeyword(WardrobeItem item, String keyword) {
  final String label =
      subcategoryLabel(item.category, item.subcategory);
  final List<String> normalized = <String>[
    _normalize(item.name),
    _normalize(label),
    _normalize(item.color),
    for (final String t in item.customTags) _normalize(t),
  ];
  for (final String c in normalized) {
    if (c.isEmpty) continue;
    if (c.contains(keyword) || keyword.contains(c)) return true;
  }
  // 兜底：关键词去「子/儿」后再试（「鞋子」→「鞋」、「裤子」→「裤」），
  // 单字在衣物标签范围内足够特异，不会误匹配。
  final String stripped = keyword.replaceAll('子', '').replaceAll('儿', '');
  if (stripped.isNotEmpty && stripped != keyword) {
    for (final String c in normalized) {
      if (c.isNotEmpty && c.contains(stripped)) return true;
    }
  }
  return false;
}
