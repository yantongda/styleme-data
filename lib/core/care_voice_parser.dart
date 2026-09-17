/// 护理类语音指令解析（纯函数、零依赖、可单测）。
///
/// 触发词例：「这件怎么洗」「毛衣怎么洗」「羽绒服怎么护理」「皮鞋怎么保养」。
///
/// 必须在统一指令表（`voice_commands.dart`）**之前**分发：含「这件」的护理
/// 指令会被 itemCommand 的意图词吃掉而误入替换单品流程。
library;

/// 护理指令解析结果。
class CareVoiceIntent {
  /// 是否命中护理类指令。
  final bool matched;

  /// 用户点名的材质 / 品类词映射后的**知识库材质 label**（如「毛衣」→「针织」）；
  /// 未点名时为空串（播报侧回退到洗衣篮 / 通用建议）。
  final String materialHint;

  const CareVoiceIntent({required this.matched, this.materialHint = ''});

  static const CareVoiceIntent none = CareVoiceIntent(matched: false);
}

/// 护理意图触发词（包含匹配）。
const List<String> kCareKeywords = <String>[
  '怎么洗',
  '如何洗',
  '怎么护理',
  '如何护理',
  '洗护',
  '怎么保养',
  '如何保养',
  '怎么熨',
  '怎么晾',
  '怎么收纳',
  '护理建议',
];

/// 品类 / 材质口语词 → 知识库材质 label（`care_knowledge.json` 的 label）。
///
/// 仅当用户点名时给出 [CareVoiceIntent.materialHint]；表值必须与知识库
/// `label` 完全一致（`care_voice_parser_test.dart` 有一条一致性测试兜底）。
const Map<String, String> kCareMaterialHints = <String, String>{
  '纯棉': '棉',
  '全棉': '棉',
  '棉麻': '麻',
  '亚麻': '麻',
  '苎麻': '麻',
  '真丝': '丝绸',
  '桑蚕丝': '丝绸',
  '缎面': '丝绸',
  '丝绸': '丝绸',
  '毛呢': '羊毛',
  '呢料': '羊毛',
  '呢大衣': '羊毛',
  '西装': '羊毛',
  '羊毛': '羊毛',
  '羊绒': '羊绒',
  '开司米': '羊绒',
  '牛仔裤': '牛仔',
  '丹宁': '牛仔',
  '牛仔': '牛仔',
  '真皮': '皮革',
  '牛皮': '皮革',
  '皮衣': '皮革',
  '皮包': '皮革',
  '皮鞋': '皮革',
  '皮革': '皮革',
  '乔其纱': '雪纺',
  '雪纺': '雪纺',
  '聚酯纤维': '涤纶',
  '化纤': '涤纶',
  '速干': '涤纶',
  '涤纶': '涤纶',
  '鸭绒': '羽绒',
  '鹅绒': '羽绒',
  '羽绒服': '羽绒',
  '羽绒': '羽绒',
  '毛线': '针织',
  '羊毛衫': '针织',
  '毛衣': '针织',
  '线衫': '针织',
  '针织': '针织',
  '棉服': '棉',
  '卫衣': '棉',
  '衬衫': '棉',
  'T恤': '棉',
};

/// 解析护理类语音指令（纯函数）。
///
/// 命中返回 `matched == true`；未命中返回 [CareVoiceIntent.none]。
/// 「衣服洗好了 / 洗完了 / 放进洗衣篮」等生命周期指令**不在此解析**
/// （由 maintenance 分发链处理，避免双响应）。
CareVoiceIntent parseCareVoiceCommand(String text) {
  final String t = text.trim();
  if (t.isEmpty) return CareVoiceIntent.none;

  // 防误伤：生命周期 / 维护类说法优先让路（它们含「洗」但不问「怎么洗」）。
  const List<String> kNotCare = <String>[
    '洗好了',
    '洗完了',
    '洗衣篮',
    '放进洗衣',
    '送去洗',
    '开始洗',
  ];
  for (final String kw in kNotCare) {
    if (t.contains(kw)) return CareVoiceIntent.none;
  }

  bool matched = false;
  for (final String kw in kCareKeywords) {
    if (t.contains(kw)) {
      matched = true;
      break;
    }
  }
  if (!matched) return CareVoiceIntent.none;

  // 提取点名的材质 / 品类词（按表序首个命中；词表按「长词优先」排列，
  // 保证「羽绒服」先于「羽绒」、「牛仔裤」先于「牛仔」命中）。
  for (final MapEntry<String, String> e in kCareMaterialHints.entries) {
    if (t.contains(e.key)) {
      return CareVoiceIntent(matched: true, materialHint: e.value);
    }
  }
  return const CareVoiceIntent(matched: true);
}
