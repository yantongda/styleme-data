/// 统一语音指令表（「以试衣镜为基准」§四·统一交互指令）。
///
/// 手机端与试衣镜共用同一套指令解析，保证「用户在手机上说的每句话，
/// 到试衣镜上都能用」。解析为**纯函数**（可单元测试），两端零差异。
///
/// 指令优先级（从高到低，见 [parse]）：
/// 1. 确认（就这套 / 满意）
/// 2. 换一套（换一套 / 换一身）
/// 3. 单品查看（看看外套 / 换成牛仔裤）
/// 4. 导航（打开衣橱 / 设置 / 录入 / 整理）
/// 5. 推荐意图（今天穿什么 / 场合词）
library;

import 'constants.dart';

/// 统一语音指令意图。
enum VoiceIntent {
  /// 确认当前搭配（「就这套」「满意」）。
  confirm,

  /// 换一套（「换一套」「换一身」）。
  changeOutfit,

  /// 查看 / 替换某单品（「看看外套」「换成牛仔裤」）。
  itemCommand,

  /// 导航（「打开衣橱」「设置」「帮我录入」「整理」）。
  navigate,

  /// 推荐意图（「今天穿什么」「给我搭配」或场合词）。
  recommend,

  /// 未识别。
  none,
}

/// 统一语音指令解析结果。
class VoiceCommand {
  /// 解析出的意图。
  final VoiceIntent intent;

  /// 单品关键词（itemCommand 时非空，如「外套」「牛仔裤」）。
  final String itemKeyword;

  /// 场合（recommend 时非空，如「运动」「约会」）。
  final String occasion;

  /// 导航目标（navigate 时非空：wardrobe/settings/profile/capture/organize）。
  final String route;

  const VoiceCommand({
    this.intent = VoiceIntent.none,
    this.itemKeyword = '',
    this.occasion = '',
    this.route = '',
  });

  static const VoiceCommand empty = VoiceCommand();
}

/// 确认指令关键词。
const List<String> kConfirmKeywords = <String>[
  '就这套',
  '就这',
  '满意',
  '就这样',
  '就这套吧',
];

/// 换一套指令关键词。
const List<String> kChangeKeywords = <String>['换一套', '换一身', '换件', '再换'];

/// 推荐意图关键词（不含具体场合，作为兜底）。
const List<String> kRecommendKeywords = <String>[
  '今天穿什么',
  '给我搭配',
  '帮我搭配',
  '搭配',
  '推荐',
  '穿什么',
];

/// 场合词 → 场合码（推荐意图的细分）。
const Map<String, String> kOccasionKeywords = <String, String>{
  '运动': '运动',
  '健身': '运动',
  '跑步': '运动',
  '约会': '约会',
  '聚会': '约会',
  '相亲': '约会',
  '旅行': '旅行',
  '出游': '旅行',
  '居家': '居家',
  '正式': '正式',
  '婚礼': '正式',
  '上班': '正式',
  '通勤': '通勤',
};

/// 导航指令关键词 → 路由。
const Map<String, String> kNavigateKeywords = <String, String>{
  '帮我录入': 'capture',
  '录衣服': 'capture',
  '添加衣服': 'capture',
  '录一件': 'capture',
  '打开衣橱': 'wardrobe',
  '看看衣橱': 'wardrobe',
  '衣橱': 'wardrobe',
  '设置': 'settings',
  '打开设置': 'settings',
  '档案': 'profile',
  '我的资料': 'profile',
  '整理': 'organize',
  '打开整理': 'organize',
  '待整理': 'organize',
  '归位列表': 'organize',
};

/// 统一解析语音指令（纯函数，两端共用）。
///
/// 返回 [VoiceCommand]，未识别返回 `intent == none`。
VoiceCommand parseVoiceCommand(String text) {
  final String t = text.trim();
  if (t.isEmpty) return VoiceCommand.empty;

  // 1) 确认。
  for (final String kw in kConfirmKeywords) {
    if (t.contains(kw)) {
      return const VoiceCommand(intent: VoiceIntent.confirm);
    }
  }

  // 2) 换一套。
  for (final String kw in kChangeKeywords) {
    if (t.contains(kw)) {
      return const VoiceCommand(intent: VoiceIntent.changeOutfit);
    }
  }

  // 3) 单品查看 / 替换（「看看」「换成」「换」+ 品类词）。
  final String? itemKw = _extractItemKeyword(t);
  if (itemKw != null) {
    return VoiceCommand(intent: VoiceIntent.itemCommand, itemKeyword: itemKw);
  }

  // 4) 导航。
  for (final MapEntry<String, String> e in kNavigateKeywords.entries) {
    if (t.contains(e.key)) {
      return VoiceCommand(intent: VoiceIntent.navigate, route: e.value);
    }
  }

  // 5) 场合（细分推荐）。
  for (final MapEntry<String, String> e in kOccasionKeywords.entries) {
    if (t.contains(e.key)) {
      return VoiceCommand(
        intent: VoiceIntent.recommend,
        occasion: e.value,
      );
    }
  }

  // 6) 推荐兜底。
  for (final String kw in kRecommendKeywords) {
    if (t.contains(kw)) {
      return const VoiceCommand(intent: VoiceIntent.recommend);
    }
  }

  return VoiceCommand.empty;
}

/// 提取单品关键词（「看看外套」「换成牛仔裤」中的品类/子分类词）。
///
/// 依赖 [kSubcategoryMap] 的品类词与常见品类词表；未命中返回 null。
String? _extractItemKeyword(String text) {
  // 需含查看 / 替换意图词，避免把「今天穿什么」误判为单品指令。
  final bool wantsItem = text.contains('看看') ||
      text.contains('换成') ||
      text.contains('换件') ||
      text.contains('找找') ||
      text.contains('找件') ||
      text.contains('这件') ||
      text.contains('那件');
  if (!wantsItem) return null;

  // 子分类词（风衣 / 牛仔裤 / 运动鞋…）。
  for (final MapEntry<String, Map<String, String>> cat
      in kSubcategoryMap.entries) {
    for (final MapEntry<String, String> sub in cat.value.entries) {
      if (text.contains(sub.value)) return sub.value;
    }
  }
  // 常见品类词。
  const List<String> catWords = <String>[
    '上衣', '上装', 'T恤', '衬衫', '毛衣', '卫衣', '外套', '大衣',
    '裤子', '牛仔裤', '裙子', '鞋', '运动鞋', '皮鞋', '靴子',
    '配饰', '包', '帽子', '围巾', '腰带',
  ];
  for (final String w in catWords) {
    if (text.contains(w)) return w;
  }
  return null;
}
