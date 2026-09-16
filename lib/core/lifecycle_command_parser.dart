import '../models/storage_furniture.dart';
import '../models/wardrobe_item.dart';
import 'batch_assign_parser.dart';

/// 衣橱生命周期语音指令意图（生命周期管理专用，位置移动等仍走 LocationService）。
enum LifecycleIntent {
  /// 「临时位置里有什么」→ 查询未归位临时位置。
  listTemporary,

  /// 「全部放回衣柜 / 全部归位」→ 批量恢复 worn_today + 临时位置。
  restoreAll,

  /// 「外衣挂起来 / 内衣放抽屉」→ 按品类→分区类型批量归位。
  categoryAssign,

  /// 「今天穿的都洗了」→ worn_today 批量转 washing。
  toWashing,

  /// 「洗的衣服晾起来」→ washing 批量转 drying。
  toDrying,

  /// 「晾的衣服收起来」→ drying 批量转 clean。
  dryToClean,

  /// 未命中。
  none,
}

/// 解析结果（指令意图 + 附带信息）。
class LifecycleParseResult {
  final LifecycleIntent intent;

  /// [LifecycleIntent.categoryAssign] 时的品类码（outer/top/bottom/shoes…）。
  final String? category;

  /// [LifecycleIntent.categoryAssign] 时的目标分区类型（rail/drawer/shelf…）。
  final String? zoneType;

  /// [LifecycleIntent.categoryAssign] 时解析出的动作标签（挂/抽屉/叠），供追问用。
  final String? actionLabel;

  const LifecycleParseResult({
    required this.intent,
    this.category,
    this.zoneType,
    this.actionLabel,
  });

  static const LifecycleParseResult none =
      LifecycleParseResult(intent: LifecycleIntent.none);
}

/// 解析衣橱生命周期语音指令（**纯函数、零网络、可单测**）。
///
/// 识别规则（按优先级，命中即返回）：
/// 1. 临时位置查询：「临时位置」「临时放的」「先放」「随手放」+ 疑问词（有/哪些/在哪/什么）。
/// 2. 全部放回衣柜：「全部放回 / 都放回 / 全部归位 / 放回原处 / 都归位」。
/// 3. 按品类归位：「外衣/外套/内衣/裤子/鞋子…」+「挂起来/放抽屉/叠起来」。
/// 4. 洗衣晾晒流转：「洗了/晾起来/收起来」+ 状态相关关键词。
LifecycleParseResult parseLifecycleCommand(String text) {
  final String t = text.replaceAll(RegExp(r'\s'), '');

  // 1) 临时位置查询（含疑问意图，区别于「先放X」祈使句）。
  if (_isTemporaryQuery(t)) {
    return const LifecycleParseResult(intent: LifecycleIntent.listTemporary);
  }

  // 2) 全部放回衣柜 / 全部归位。
  if (RegExp(r'(全部|所有|都)(放回|归位|放回原处)|放回原处').hasMatch(t) ||
      t.contains('全部归位') ||
      t.contains('都归位')) {
    return const LifecycleParseResult(intent: LifecycleIntent.restoreAll);
  }

  // 3) 按品类归位：品类 + 动作。
  final (String?, String?, String?)? cat = _matchCategoryAction(t);
  if (cat != null) {
    return LifecycleParseResult(
      intent: LifecycleIntent.categoryAssign,
      category: cat.$1,
      zoneType: cat.$2,
      actionLabel: cat.$3,
    );
  }

  // 4) 洗衣晾晒状态流转。
  //    「晾干的收了」同时含「晾干」与「收」，须先判 dryToClean（收 > 晾）。
  if (_isDryToClean(t)) {
    return const LifecycleParseResult(intent: LifecycleIntent.dryToClean);
  }
  if (_isToWashing(t)) {
    return const LifecycleParseResult(intent: LifecycleIntent.toWashing);
  }
  if (_isToDrying(t)) {
    return const LifecycleParseResult(intent: LifecycleIntent.toDrying);
  }

  return LifecycleParseResult.none;
}

/// 解析**复合**生命周期指令：按分句拆分后逐句解析，返回全部命中的结果。
///
/// [parseLifecycleCommand] 只返回首个命中项，无法处理「外衣挂起来，内衣放抽屉」
/// 这类并列复合指令——后半句会被静默丢弃（用户说了两件事，只兑现一件）。
/// 此函数复用 [splitClauses] 逐句解析并收集全部非 none 结果；对单句指令返回
/// 长度为 1 的列表，与单句解析行为一致（向后兼容）。
List<LifecycleParseResult> parseLifecycleCommands(String text) {
  final List<LifecycleParseResult> out = <LifecycleParseResult>[];
  for (final String clause in splitClauses(text)) {
    final LifecycleParseResult r = parseLifecycleCommand(clause);
    if (r.intent != LifecycleIntent.none) out.add(r);
  }
  return out;
}

// -------------------- 子匹配 --------------------

bool _isTemporaryQuery(String t) {
  if (!RegExp(r'临时位置|临时放的|先放|随手放').hasMatch(t)) return false;
  // 含疑问意图（区别于「先放X」祈使句）。
  return RegExp(r'什么|哪些|在哪|有(没有|哪些)|有哪些|列出|都有').hasMatch(t) ||
      t == '临时位置' ||
      t == '临时放的';
}

bool _isToWashing(String t) {
  // 「今天穿的都洗了」「把穿过的洗了」「这些都洗了」→ worn_today→washing。
  final bool washVerb = t.contains('洗了') || t.contains('送去洗') || t.contains('洗一洗');
  if (!washVerb) return false;
  return t.contains('今天穿') ||
      t.contains('穿过') ||
      t.contains('穿过的') ||
      t.contains('这些') ||
      t.contains('穿过的都');
}

bool _isToDrying(String t) {
  // 「晾起来」「晾一下」「晾晒」「拿去晾」→ washing→drying。
  return RegExp(r'晾(起来|一下|上|干)|晾晒|拿去晾|去晾').hasMatch(t);
}

bool _isDryToClean(String t) {
  // 「晾的衣服收起来」「干了收起来」「晾干的收了」→ drying→clean。
  final bool collect = t.contains('收起来') || t.contains('收了') || t.contains('收好');
  if (!collect) return false;
  return t.contains('晾') || t.contains('干了') || t.contains('晾干');
}

/// 品类 → 动作 → 分区类型映射。
/// 返回 (category, zoneType, actionLabel)；未命中返回 null。
(String?, String?, String?)? _matchCategoryAction(String t) {
  // 动作关键词（含「挂/抽屉/叠」）。
  String? zoneType;
  String? actionLabel;
  // 分区类型码只能取 rail / shelf / drawer / other（见 constants.dart 的
  // kZoneTypeMap / storage_furniture.dart 的 ZoneType）。旧实现把「挂起来」
  // 解析为 'hanging'——该值并非合法分区类型，导致「外衣挂起来」在真实数据上
  // 永远匹配不到分区（永远播报「还没有挂区分区」），已修正为 rail（挂杆）。
  if (RegExp(r'挂(起来|上|着)?').hasMatch(t)) {
    zoneType = ZoneType.rail;
    actionLabel = '挂杆';
  } else if (t.contains('抽屉')) {
    zoneType = ZoneType.drawer;
    actionLabel = '抽屉';
  } else if (RegExp(r'叠(起来|上|好)?').hasMatch(t)) {
    zoneType = ZoneType.shelf;
    actionLabel = '层板';
  }
  if (zoneType == null) return null;

  // 品类关键词。
  if (RegExp(r'外衣|外套|大衣|风衣|棉服|羽绒服|上衣').hasMatch(t)) {
    return ('outer', zoneType, actionLabel);
  }
  if (RegExp(r'内衣|背心|打底|衬衫|T恤|毛衣').hasMatch(t)) {
    return ('top', zoneType, actionLabel);
  }
  if (RegExp(r'裤(子|子)?|牛仔裤|休闲裤|短裤').hasMatch(t)) {
    return ('bottom', zoneType, actionLabel);
  }
  if (RegExp(r'鞋(子|子)?').hasMatch(t)) {
    return ('shoes', zoneType, actionLabel);
  }
  return (null, zoneType, actionLabel);
}

/// 在全部分区中找一个指定 zone_type 的分区（优先第一个匹配）。
/// 返回 null 表示无匹配（调用方应追问「想放到哪个具体分区」）。
StorageZone? findZoneByType(Iterable<StorageZone> zones, String zoneType) {
  for (final StorageZone z in zones) {
    if (z.zoneType == zoneType) return z;
  }
  return null;
}

/// 换季收纳目标分区：按**名称**找「收纳箱 / 储物箱 / 箱」类分区。
///
/// 注：本项目合法 zone_type 只有 rail / shelf / drawer / other（见
/// constants.dart 的 kZoneTypeMap），**并不存在 `storage_box` 类型**，
/// 因此按名称识别收纳容器，而不是按类型码。找不到时返回 null，调用方应退回
/// 「临时收纳」语义（placeTemporaryBulk），而不是用阻塞式选择器打断语音流程。
StorageZone? findSeasonalBoxZone(Iterable<StorageZone> zones) {
  for (final StorageZone z in zones) {
    final String n = z.zoneName;
    if (n.contains('收纳') || n.contains('储物') || n.contains('箱')) return z;
  }
  return null;
}

/// 判断品类码是否匹配（兼容子分类：outer 包含外套，top 含衬衫等）。
bool categoryMatches(WardrobeItem item, String category) {
  if (item.category == category) return true;
  // 外衣类泛指：outer 与含「外套」的 subcategory。
  if (category == 'outer') return item.category == 'outer';
  return false;
}

/// 品类码 → 中文（语音播报用）。
String categoryChineseLabel(String? category) {
  switch (category) {
    case 'outer':
      return '外衣';
    case 'top':
      return '上衣';
    case 'bottom':
      return '裤子';
    case 'shoes':
      return '鞋子';
    default:
      return '衣物';
  }
}
