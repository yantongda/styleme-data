import 'dart:convert';

import 'body_shape.dart';
import 'constants.dart';
import '../models/user_profile.dart';
import '../models/wardrobe_item.dart';

/// LLM 穿搭推荐提示词模板（**纯函数，可单元测试**）。
///
/// 输入由四部分组成，分别落入四个标记段：
/// - `[PROFILE]`：用户档案（性别 / 年龄区间 / 身高体重 / 体型 / 肤色 / 风格 / 常去场合）
/// - `[WARDROBE]`：衣橱候选清单（结构化描述，LLM 可读）
/// - `[WEATHER]`：天气（温度 / 状况 / 风力 / 体感区间）
/// - `[OCCASION]`：出席场合（办公 / 约会 / 运动 …）
///
/// 输出约束为**严格 JSON**（见 [kOutfitJsonSchema]），含推荐搭配、理由与
/// 备选方案（alternatives）。
///
/// 设计要点：
/// - 兼容降级：仍输出 `[CANDIDATES]` JSON 段，规则引擎（[LocalLlm]）在
///   LLM 不可用时用同一份 prompt 生成兜底结果，保证两条路径输入一致；
/// - 上下文控制：候选单品按 [kMaxPromptCandidates] 截断（1.5B 模型
///   n_ctx 有限，过长会挤占生成空间并拖慢首 token）。
class LlmPrompt {
  LlmPrompt._();

  /// Prompt 中最多携带的候选单品数（超出按分类多样性截断）。
  ///
  /// Qwen2.5-1.5B 常用 n_ctx=1024；每条候选约 60~80 token，
  /// 16 条约 1100 token 已达上限，故取 12 留足生成空间。
  static const int kMaxPromptCandidates = 12;

  /// 输出 JSON 结构说明（嵌入 prompt 的「输出要求」段）。
  static const String kOutfitJsonSchema = '{"outfits":[{"items":["单品id"],'
      '"reason":"推荐理由（一句话，40字内）",'
      '"voice_text":"语音播报文本（25字内，口语化）",'
      '"alternatives":[{"items":["单品id"],"reason":"备选理由"}]}]}';

  /// 系统指令（角色 + 任务 + 硬约束）。
  static const String kSystemInstruction = '你是本地穿搭助手，只依据给定的候选'
      '单品做搭配，不能凭空发明不存在的衣物。';

  /// 构建完整 Prompt（四段输入 + 输出约束）。
  ///
  /// [candidates] 为规则过滤后的候选单品；[weatherLine] 为结构化天气描述
  /// （见 `WeatherInfo.toPromptLine`）；[occasion] 为出席场合中文文本。
  static String buildOutfitPrompt({
    required UserProfile profile,
    required List<WardrobeItem> candidates,
    required String weatherLine,
    required String occasion,
  }) {
    final List<WardrobeItem> truncated = truncateCandidates(candidates);
    final List<Map<String, Object?>> candidateJson = truncated
        .map((WardrobeItem it) => <String, Object?>{
              'id': it.id,
              'category': it.category,
              'subcategory': it.subcategory,
              'color': it.color,
              'material': it.material,
              'fit': it.fit,
              'pattern': it.pattern,
              'season': it.season,
              'wear_count': it.wearCount,
            })
        .toList();

    return '''
$kSystemInstruction

[PROFILE]
${buildProfileSection(profile)}
[/PROFILE]

[WEATHER]
${weatherLine.isEmpty ? '未知' : weatherLine}
[/WEATHER]

[OCCASION]
${occasion.isEmpty ? '日常' : occasion}
[/OCCASION]

[WARDROBE]
${buildWardrobeSection(truncated)}
[/WARDROBE]

[CANDIDATES]
${jsonEncode(candidateJson)}
[/CANDIDATES]

输出要求：
1. 只输出 JSON，不要任何解释、不要代码块标记。
2. 输出 1-3 套搭配；每套 2-4 件，尽量覆盖上下装与鞋/外套。
3. 每套给 0-2 个备选方案（alternatives），用于「换一件」场景。
4. items / alternatives[].items 中的单品 id **必须**来自上面的候选列表。
5. reason 不超过 40 字；voice_text 口语化、不超过 25 字。
6. 格式：
$kOutfitJsonSchema
''';
  }

  /// 构建 `[PROFILE]` 段：性别 / 年龄区间 / 身高体重 / 体型 / 肤色 / 风格 / 常去场合。
  ///
  /// 隐私：只输出年龄**区间**与体型推断，不输出精确生日与三围数值。
  static String buildProfileSection(UserProfile profile) {
    final List<String> parts = <String>[];
    // AI 对用户的称呼（默认『小主』）：让模型以用户指定的称呼开场，更自然。
    parts.add('称呼${profile.appellationOrDefault}');
    final String gender = profile.genderLabelText;
    if (gender != '未填写') parts.add('性别$gender');
    final String bracket = profile.ageBracket;
    if (bracket.isNotEmpty) parts.add('年龄$bracket');
    if (profile.height != null) {
      parts.add('身高${profile.height!.toStringAsFixed(0)}cm');
    }
    if (profile.weight != null) {
      parts.add('体重${profile.weight!.toStringAsFixed(0)}kg');
    }
    // 体型：由 BMI + 三围实时推导（仅输出结论标签，不输出原始三围）。
    final String body = BodyShape.describe(
      heightCm: profile.height,
      weightKg: profile.weight,
      bust: profile.bust,
      waist: profile.waist,
      hip: profile.hip,
    );
    if (body.isNotEmpty) parts.add('体型$body');
    if (profile.skinTone.isNotEmpty) {
      parts.add('肤色${skinToneLabel(profile.skinTone)}');
    }
    if (profile.hairStyle.isNotEmpty) parts.add('发型${profile.hairStyle}');
    if (profile.stylePreferences.isNotEmpty) {
      parts.add('风格偏好${profile.stylePreferences.join('/')}');
    }
    if (profile.occasions.isNotEmpty) {
      parts.add('常去场合${profile.occasions.join('/')}');
    }
    return parts.isEmpty ? '未填写档案' : parts.join('，');
  }

  /// 构建 `[WARDROBE]` 段：编号 + 中文描述（供 LLM 理解，比 JSON 更省 token）。
  static String buildWardrobeSection(List<WardrobeItem> items) {
    if (items.isEmpty) return '（无候选单品）';
    final StringBuffer sb = StringBuffer();
    for (int i = 0; i < items.length; i++) {
      sb.writeln('${i + 1}. ${items[i].id} | ${describeItem(items[i])}');
    }
    return sb.toString().trimRight();
  }

  /// 单品 → 中文描述（如「白色 棉 T恤，修身，纯色，适合夏，已穿3次」）。
  static String describeItem(WardrobeItem it) {
    final String category = categoryLabel(it.category);
    final String sub = it.subcategory.isEmpty
        ? ''
        : subcategoryLabel(it.category, it.subcategory);
    final List<String> parts = <String>[
      if (it.color.isNotEmpty) it.color,
      if (it.material.isNotEmpty) it.material,
      if (sub.isNotEmpty) sub else category,
      if (it.fit.isNotEmpty) fitLabel(it.fit),
      if (it.pattern.isNotEmpty) patternLabel(it.pattern),
      if (it.season.isNotEmpty && it.season != 'all') '适合${seasonLabel(it.season)}',
      if (it.wearCount > 0) '已穿${it.wearCount}次',
    ];
    return parts.join('，');
  }

  /// 候选单品截断：超过 [kMaxPromptCandidates] 时按分类轮转取样，
  /// 保证各分类（上装/下装/外套/鞋/配饰）均有代表，避免全被某一类占满。
  ///
  /// 稳定性：同输入必得同输出（不引入随机，便于测试与结果复现）。
  static List<WardrobeItem> truncateCandidates(List<WardrobeItem> candidates) {
    if (candidates.length <= kMaxPromptCandidates) return candidates;
    // 按分类分桶后轮转取件（第 1 轮每类取 1 件，第 2 轮再各取 1 件……）。
    final List<String> order = <String>['top', 'bottom', 'outer', 'shoes', 'accessory'];
    final Map<String, List<WardrobeItem>> buckets = <String, List<WardrobeItem>>{};
    final List<WardrobeItem> others = <WardrobeItem>[];
    for (final WardrobeItem it in candidates) {
      if (order.contains(it.category)) {
        buckets.putIfAbsent(it.category, () => <WardrobeItem>[]).add(it);
      } else {
        others.add(it);
      }
    }
    final List<WardrobeItem> picked = <WardrobeItem>[];
    final List<List<WardrobeItem>> pools = <List<WardrobeItem>>[
      for (final String c in order) buckets[c] ?? const <WardrobeItem>[],
      others,
    ];
    bool anyLeft = true;
    int round = 0;
    while (picked.length < kMaxPromptCandidates && anyLeft) {
      anyLeft = false;
      for (final List<WardrobeItem> pool in pools) {
        if (round < pool.length) {
          picked.add(pool[round]);
          anyLeft = true;
          if (picked.length >= kMaxPromptCandidates) break;
        }
      }
      round++;
    }
    return picked;
  }
}
