import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../core/constants.dart';
import '../core/local_llm.dart';
import '../core/llm_prompt.dart';
import '../core/model_manager.dart';
import '../core/performance_settings.dart';
import '../core/personalization_service.dart';
import '../core/device_utils.dart';
import '../models/outfit.dart';
import '../models/user_profile.dart';
import '../models/wardrobe_item.dart';
import '../models/weather_info.dart';

/// 推荐请求：用户档案 + 天气 + 场合 + 衣橱可用单品。
///
/// 四部分输入对应 LLM Prompt 的四段（见 [LlmPrompt.buildOutfitPrompt]）：
/// - [profile]：用户档案（性别 / 年龄 / 体型 / 风格偏好）；
/// - [weather]：天气文本（如「中雨 20°C」），可附 [weatherInfo] 结构化版本；
/// - [occasion]：出席场合（办公 / 约会 / 运动 …）；
/// - [wardrobe]：衣橱单品（经规则过滤后送入模型）。
class RecommendationRequest {
  /// 用户档案（性别 / 年龄 / 身高体重 / 体型 / 风格偏好）。
  final UserProfile profile;

  /// 天气文本（如「中雨 20°C」）；与 [weatherInfo] 二选一，都给时优先结构化版本。
  final String weather;

  /// 结构化天气（可选）；为空时由 [weather] 文本解析。
  final WeatherInfo? weatherInfo;

  /// 出席场合（办公 / 约会 / 运动 …）。
  final String occasion;

  /// 衣橱单品（引擎内部做规则过滤）。
  final List<WardrobeItem> wardrobe;

  const RecommendationRequest({
    required this.profile,
    this.weather = '晴 25°C',
    this.weatherInfo,
    this.occasion = '日常',
    this.wardrobe = const <WardrobeItem>[],
  });

  /// 生效的天气信息：优先 [weatherInfo]，否则从 [weather] 文本解析。
  WeatherInfo get resolvedWeather =>
      weatherInfo ?? WeatherInfo.fromText(weather);
}

/// 推荐引擎异常。
class RecommendationException implements Exception {
  final String message;
  const RecommendationException(this.message);

  @override
  String toString() => message;
}

/// 穿搭推荐引擎。
///
/// 流程：**规则过滤**（季节 / 天气 / 场合）→ 构建 LLM Prompt（档案摘要 +
/// 天气 + 场合 + 候选单品）→ 本地 LLM 推理（isolate，不联网）→ 解析 JSON、
/// 校验单品 ID → 生成 [Outfit] 列表。
class RecommendationEngine {
  RecommendationEngine._();

  static final RecommendationEngine instance = RecommendationEngine._();

  /// 当前季节码（按月份推导）：3-5 春 / 6-8 夏 / 9-11 秋 / 12-2 冬。
  static String currentSeason(DateTime now) {
    final int m = now.month;
    if (m >= 3 && m <= 5) return 'spring';
    if (m >= 6 && m <= 8) return 'summer';
    if (m >= 9 && m <= 11) return 'autumn';
    return 'winter';
  }

  /// 从天气文本解析温度（摄氏度）；无法解析返回 null。
  static int? _parseTemp(String weather) {
    final RegExpMatch? m = RegExp(r'(-?\d+)\s*°?C?').firstMatch(weather);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  // ==================== 主入口 ====================

  /// 生成推荐（异步、隔离执行，不阻塞 UI）。
  ///
  /// **主路径 = 本地 LLM 推理**（llama.cpp 在常驻 isolate 内执行）：
  /// 规则过滤 → 四段结构化 Prompt → [ModelManager.runInference] → JSON 解析
  /// → 个性化重排。
  ///
  /// **安全降级链**（任一环节失败即下沉一级，保证永远有结果）：
  /// 1. LLM 推理异常 / 超时 → 规则引擎组套（[_ruleEngineRecommend]）；
  /// 2. LLM 输出解析为空 / 单品 ID 全非法 → 同上；
  /// 3. 低端设备（[DeviceTier.low]）→ 直接走规则引擎，不加载模型
  ///    （1GB 模型加载会拖垮低端机，且无 GPU 加速时首响不可接受）；
  /// 4. 候选单品不足 → 抛 [RecommendationException]，UI 给出引导。
  Future<List<Outfit>> recommend(RecommendationRequest request) async {
    if (request.wardrobe.isEmpty) {
      throw const RecommendationException('衣橱还是空的，先添加几件单品吧');
    }
    // 0) 低端设备降级：跳过 LLM 加载与推理，直接走规则引擎 + 模板文案，
    //    释放内存并消除首响延迟（无模型加载，即时推荐）。
    if (PerformanceSettings.instance.effectiveTier ==
        DeviceTier.low) {
      return _ruleEngineRecommend(request);
    }
    // 1) 规则过滤（季节 / 天气 / 场合）：LLM 只从合规候选中挑，避免模型
    //    幻觉推荐羽绒服过夏、皮鞋踩雨。
    final List<WardrobeItem> candidates = _ruleFilter(request);
    // 2) 懒加载 LLM 模型（首次推荐时触发；加载发生在常驻 isolate 内，
    //    进度经 ModelManager 上报，主线程不阻塞）。无模型文件时标记为
    //    「规则兜底」，后续推理由 LLMService 自动降级。
    await ModelManager.instance.ensureLlm();
    // 3) 构建四段结构化 Prompt（档案 / 天气 / 场合 / 衣橱）。
    final String prompt = buildPrompt(request, candidates);
    // 4) LLM 推理（isolate 内 llama.cpp；异常自动降级规则引擎）。
    // ⚠️ 超时兜底：模型文件损坏 / isolate 死锁会让推理永久挂起，用户卡在
    // 「正在为你搭配…」无结果（2026-10-01 真机「文字输入后无法发出」根因之一）。
    // 超时即降级规则引擎，保证推荐永远有结果。
    List<Outfit> outfits = <Outfit>[];
    try {
      final String raw = await ModelManager.instance
          .runInference<String>(ModelType.llm, prompt)
          .timeout(const Duration(seconds: 15), onTimeout: () {
        throw TimeoutException('LLM 推理超时（15s）');
      });
      outfits = parseOutfits(raw, request.wardrobe);
    } catch (e) {
      // 推理 / 解析异常 → 下沉规则引擎（不中断 UI）。
      _lastError = 'LLM 推理不可用，已降级规则引擎：$e';
      outfits = <Outfit>[];
    }
    if (outfits.isEmpty) {
      // 模型输出无效（空 / 格式错 / 单品 ID 全非法）→ 规则引擎兜底。
      return _ruleEngineRecommend(request);
    }
    // 5) 端侧个性化重排：按用户偏好调整排序（无个性化模型时原样返回）。
    return PersonalizationService.instance.rerank(outfits, request.occasion);
  }

  /// 最近一次降级原因（调试 / 设置页展示；成功为 null）。
  String? _lastError;
  String? get lastError => _lastError;

  /// 低端设备规则引擎路径：不加载 LLM，复用与 LLM 一致的确定性组套逻辑
  /// 直接产出模板文案推荐结果。
  Future<List<Outfit>> _ruleEngineRecommend(
    RecommendationRequest request,
  ) async {
    final List<WardrobeItem> filtered = _ruleFilter(request);
    // 候选无法组套（单一分类）时逐级放宽季节限制；此为真实缺陷修复——
    // 否则小衣橱 + 季节过滤会直接抛「没有生成有效推荐」。
    final List<WardrobeItem> candidates =
        relaxFiltersForComposability(request, filtered) ?? filtered;
    if (candidates.isEmpty) {
      throw const RecommendationException('没有生成有效推荐，请重试');
    }
    // 候选单品映射为 LLM Prompt 同款 JSON，保证组套逻辑统一。
    final List<Map<String, dynamic>> candidateJson = candidates
        .map((WardrobeItem it) => <String, dynamic>{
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
    final List<Map<String, dynamic>> outfits = LocalLlm.buildRuleOutfits(
      candidateJson,
      occasion: request.occasion,
      // 以时间作种子，保证「换一套」能产出不同组合且结果可复现。
      seed: DateTime.now().millisecondsSinceEpoch,
    );
    final List<Outfit> result = parseOutfits(
      jsonEncode(<String, dynamic>{'outfits': outfits}),
      request.wardrobe,
    );
    if (result.isEmpty) {
      throw const RecommendationException('没有生成有效推荐，请重试');
    }
    // 低端规则路径同样应用端侧个性化重排。
    return PersonalizationService.instance.rerank(result, request.occasion);
  }

  // ==================== 规则过滤 ====================

  /// 规则过滤：排除季节不符、天气不宜、场合不符的单品。
  ///
  /// 过滤结果非空即采用；仅当过滤后为空时逐级放宽（先只做场合过滤，
  /// 再回退全部），避免极端小衣橱时无法推荐。
  ///
  /// **注意**：本方法只保证「候选非空」，不保证候选**可组套**（组套要求至少
  /// 覆盖 2 个分类，见 [LocalLlm.buildRuleOutfits]）。小衣橱在季节过滤后可能
  /// 只剩单一分类（如夏季只有 top/bottom/shoes，无 outer），此时需由
  /// [relaxFiltersForComposability] 进一步放宽。
  List<WardrobeItem> _ruleFilter(RecommendationRequest request) {
    return _ruleFilterWith(request, applySeason: true);
  }

  /// 规则过滤（可控是否施加季节过滤）。
  ///
  /// [applySeason] 为 false 时跳过季节判定，用于「季节过滤导致候选无法组套」
  /// 时的第二级放宽。
  List<WardrobeItem> _ruleFilterWith(
    RecommendationRequest request, {
    required bool applySeason,
  }) {
    final String season = currentSeason(DateTime.now());
    final int? temp = _parseTemp(request.weather);
    final String weather = request.weather;
    final String occasion = request.occasion;

    bool keep(WardrobeItem it) {
      // 仅推荐「干净可穿」且在柜的单品：排除丢失、捐赠、已穿/待洗/破损等
      // 非 clean 状态（status 字段语义见 constants.dart）。
      if (!it.isActive) return false;
      if (it.status != kStatusClean) return false;
      // 季节：明确指定且与当前季节不符则排除（'all' 四季皆宜）。
      if (applySeason &&
          it.season.isNotEmpty &&
          it.season != 'all' &&
          it.season != season) {
        return false;
      }
      // 天气：雨天不推荐皮鞋（皮革鞋面怕水）。
      if (weather.contains('雨') && _isLeatherShoe(it)) return false;
      // 天气：高温（≥30°C 或描述含「热」）不推荐羽绒服 / 大衣。
      if ((temp != null && temp >= 30) || weather.contains('热')) {
        if (it.subcategory == 'down' || it.subcategory == 'coat') return false;
      }
      // 天气：低温不推荐凉鞋 / 短裤。
      if ((temp != null && temp <= 8) || weather.contains('冷')) {
        if (it.subcategory == 'sandals' || it.subcategory == 'shorts') {
          return false;
        }
      }
      return true;
    }

    final List<WardrobeItem> filtered = request.wardrobe
        .where(keep)
        .where((WardrobeItem it) => _fitOccasion(it, occasion))
        .toList();
    if (filtered.isNotEmpty) return filtered;

    // 放宽 1：仅做场合过滤。
    final List<WardrobeItem> byOccasion = request.wardrobe
        .where((WardrobeItem it) => _fitOccasion(it, occasion))
        .toList();
    if (byOccasion.isNotEmpty) return byOccasion;

    // 放宽 2：衣橱极小或全部不合适，回退「干净可穿」单品（仍排除丢失/捐赠/
    // 破损/已穿，保证推荐结果可被实际穿着）；若确实无干净单品则返回空。
    return request.wardrobe
        .where((WardrobeItem it) => it.isActive && it.status == kStatusClean)
        .toList();
  }

  /// 是否皮鞋（category=shoes 且子类为皮鞋或材质为皮革）。
  bool _isLeatherShoe(WardrobeItem it) {
    if (it.category != 'shoes') return false;
    return it.subcategory == 'leather' || it.material.contains('皮革');
  }

  /// 第二级放宽：**候选无法组套时**逐步放开季节限制。
  ///
  /// 动机（真实缺陷）：夏季穿羽绒服的请求会被 `_ruleFilter` 的季节规则正确
  /// 排除，但如果同时把「T恤/短裤/球鞋」写在同一个极小衣橱里，剩余候选只有
  /// top/bottom/shoes 三类且**无 outer**，[LocalLlm.buildRuleOutfits] 仍可组套；
  /// 而当候选被压到**单一分类**（nonEmpty < 2）时会返回空，导致
  /// [recommend] 抛出「没有生成有效推荐，请重试」——用户看到的是失败，
  /// 而不是「换一套」。
  ///
  /// 处理：先按「去掉季节限制、保留天气+场合」重试；仍无法组套时返回 null，
  /// 由调用方决定是否兜底。**天气硬约束（雨天皮鞋 / 高温羽绒服）永不放开**。
  ///
  /// 返回：可直接组套的候选；无法组套返回 null。
  List<WardrobeItem>? relaxFiltersForComposability(
    RecommendationRequest request,
    List<WardrobeItem> primary,
  ) {
    if (_canCompose(primary)) return primary;
    // 放宽：去掉季节限制（天气 / 场合 / 状态约束保留）。
    final List<WardrobeItem> noSeason =
        _ruleFilterWith(request, applySeason: false);
    if (_canCompose(noSeason)) return noSeason;
    return null;
  }

  /// 候选是否可组套：至少覆盖 2 个非空分类（与 [LocalLlm.buildRuleOutfits]
  /// 的 `nonEmpty.length < 2` 判据保持一致）。
  bool _canCompose(List<WardrobeItem> candidates) {
    final Set<String> categories =
        candidates.map((WardrobeItem it) => it.category).toSet();
    return categories.length >= 2;
  }

  /// 场合适配：运动场合排除高跟鞋/皮鞋；正式场合排除拖鞋/短裤等。
  bool _fitOccasion(WardrobeItem it, String occasion) {
    if (occasion.contains('运动') || occasion.contains('健身')) {
      return it.subcategory != 'highheel' && it.subcategory != 'leather';
    }
    if (occasion.contains('约会') ||
        occasion.contains('正式') ||
        occasion.contains('聚会')) {
      return it.subcategory != 'slippers' && it.subcategory != 'shorts';
    }
    if (occasion.contains('通勤') || occasion.contains('上班')) {
      return it.subcategory != 'slippers' &&
          it.subcategory != 'sandals' &&
          it.subcategory != 'shorts';
    }
    return true; // 居家 / 旅行 / 日常：不限制。
  }

  // ==================== Prompt 构建 ====================

  /// 构建四段结构化 LLM Prompt（**对外公开，便于测试与多场景复用**）。
  ///
  /// 段结构见 [LlmPrompt.buildOutfitPrompt]：
  /// `[PROFILE]` 档案 / `[WEATHER]` 天气 / `[OCCASION]` 场合 / `[WARDROBE]` 衣橱，
  /// 外加 `[CANDIDATES]` JSON（规则降级路径解析用）。
  static String buildPrompt(
    RecommendationRequest request,
    List<WardrobeItem> candidates,
  ) {
    return LlmPrompt.buildOutfitPrompt(
      profile: request.profile,
      candidates: candidates,
      // 结构化天气优先（温度 / 状况 / 风力 / 体感），解析不出时回退原始文本。
      weatherLine: request.resolvedWeather.toPromptLine(),
      occasion: request.occasion,
    );
  }

  // ==================== JSON 解析与校验 ====================

  /// 解析 LLM 输出为 [Outfit] 列表；单品 ID 必须存在于衣橱中。
  /// 解析模型输出文本为 [Outfit] 列表（**公开便于测试**）。
  ///
  /// 校验链：剥 ```json 包裹 → 括号配平取 JSON → 校验 `outfits` 结构 →
  /// 逐套校验单品 ID（必须存在于衣橱、去重、最多 4 件）→ 解析备选方案。
  /// 任何一套校验失败即跳过；全部失败返回空列表（调用方降级规则引擎）。
  static List<Outfit> parseOutfits(String raw, List<WardrobeItem> wardrobe) {
    final String json = extractJson(raw);
    final dynamic decoded;
    try {
      decoded = jsonDecode(json);
    } catch (_) {
      throw const RecommendationException('推荐解析失败，请重试');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const RecommendationException('推荐结果格式不正确');
    }

    final Map<String, WardrobeItem> byId = <String, WardrobeItem>{
      for (final WardrobeItem it in wardrobe) it.id: it,
    };
    final dynamic rawOutfits = decoded['outfits'];
    if (rawOutfits is! List) {
      throw const RecommendationException('推荐结果缺少 outfits');
    }

    final List<Outfit> outfits = <Outfit>[];
    for (final dynamic rawOutfit in rawOutfits) {
      if (rawOutfit is! Map<String, dynamic>) continue;
      final dynamic rawItems = rawOutfit['items'];
      if (rawItems is! List) continue;

      // 校验单品 ID 有效且在衣橱中，去重，最多 4 件。
      final List<OutfitItem> items = _parseItems(rawItems, byId);
      if (items.isEmpty) continue;

      // 备选方案：最多 2 条，同样做 ID 校验（非法备选整条丢弃）。
      final List<OutfitAlternative> alternatives = _parseAlternatives(
        rawOutfit['alternatives'],
        byId,
        mainItems: items,
      );

      outfits.add(Outfit(
        id: const Uuid().v4(),
        items: items,
        reason: (rawOutfit['reason'] as String?)?.trim() ?? '',
        voiceText: _clampVoiceText(
          (rawOutfit['voice_text'] as String?)?.trim() ?? '',
          items,
        ),
        alternatives: alternatives,
      ));
    }
    return outfits;
  }

  /// 解析单品 ID 列表：过滤非字符串 / 不在衣橱 / 重复项，最多保留 4 件。
  static List<OutfitItem> _parseItems(
    dynamic rawItems,
    Map<String, WardrobeItem> byId,
  ) {
    final List<OutfitItem> items = <OutfitItem>[];
    if (rawItems is! List) return items;
    for (final dynamic rawId in rawItems) {
      if (rawId is! String) continue;
      final WardrobeItem? it = byId[rawId];
      if (it == null) continue; // 不在衣橱中 → 丢弃该件（模型幻觉防护）
      if (items.any((OutfitItem e) => e.itemId == rawId)) continue;
      items.add(OutfitItem(itemId: rawId, item: it));
      if (items.length >= 4) break;
    }
    return items;
  }

  /// 解析备选方案列表（LLM 输出 `alternatives`）：最多 2 条，每条最多 4 件。
  ///
  /// 备选与主推完全相同的组合会被丢弃（无替换意义）。
  static List<OutfitAlternative> _parseAlternatives(
    dynamic rawAlternatives,
    Map<String, WardrobeItem> byId, {
    List<OutfitItem>? mainItems,
  }) {
    final List<OutfitAlternative> result = <OutfitAlternative>[];
    if (rawAlternatives is! List) return result;
    final String mainKey =
        (mainItems ?? const <OutfitItem>[]).map((OutfitItem e) => e.itemId).join(',');
    for (final dynamic rawAlt in rawAlternatives) {
      if (rawAlt is! Map<String, dynamic>) continue;
      final List<OutfitItem> altItems = _parseItems(rawAlt['items'], byId);
      if (altItems.isEmpty) continue;
      final String key = altItems.map((OutfitItem e) => e.itemId).join(',');
      if (key == mainKey && mainKey.isNotEmpty) continue;
      result.add(OutfitAlternative(
        items: altItems,
        reason: (rawAlt['reason'] as String?)?.trim() ?? '',
      ));
      if (result.length >= 2) break;
    }
    return result;
  }

  /// 语音播报文本兜底：模型未给出或超长时，用单品描述拼一句（≤50 字）。
  static String _clampVoiceText(String text, List<OutfitItem> items) {
    if (text.isNotEmpty && text.length <= 50) return text;
    if (text.length > 50) return text.substring(0, 50);
    // 模型未给 voice_text：由单品颜色 + 子类拼一句（保证语音可播报）。
    final List<String> labels = <String>[];
    for (final OutfitItem e in items) {
      final WardrobeItem? it = e.item;
      if (it == null) continue;
      final String color = it.color;
      final String sub = it.subcategory.isEmpty
          ? categoryLabel(it.category)
          : subcategoryLabel(it.category, it.subcategory);
      labels.add('$color$sub');
    }
    final String fallback =
        labels.isEmpty ? '为你搭配了一套' : '推荐${labels.join('配')}';
    return fallback.length <= 50 ? fallback : fallback.substring(0, 50);
  }

  /// 从 LLM 输出中提取 JSON：剥掉 ```json 包裹与前后缀文字。
  ///
  /// 小模型常夹带解释文字或产生截断输出，故按「括号配平」扫描出第一个完整
  /// JSON 对象（跳过字符串内的花括号），配平失败再退化为「首 { 到尾 }」。
  static String extractJson(String raw) {
    final String trimmed = raw.trim();
    // ```json ... ``` 包裹。
    final RegExpMatch? fenced =
        RegExp(r'```(?:json)?\s*([\s\S]*?)\s*```').firstMatch(trimmed);
    if (fenced != null) return fenced.group(1)!.trim();

    // 括号配平扫描（忽略字符串字面量内的括号，支持转义）。
    final int start = trimmed.indexOf('{');
    if (start >= 0) {
      int depth = 0;
      bool inString = false;
      bool escaped = false;
      for (int i = start; i < trimmed.length; i++) {
        final String ch = trimmed[i];
        if (escaped) {
          escaped = false;
          continue;
        }
        if (ch == '\\') {
          escaped = inString;
          continue;
        }
        if (ch == '"') {
          inString = !inString;
          continue;
        }
        if (inString) continue;
        if (ch == '{') {
          depth++;
        } else if (ch == '}') {
          depth--;
          if (depth == 0) return trimmed.substring(start, i + 1);
        }
      }
      // 未配平（输出被截断）：回退「首 { 到尾 }」，交由 jsonDecode 报错降级。
      final int end = trimmed.lastIndexOf('}');
      if (end > start) return trimmed.substring(start, end + 1);
    }
    return trimmed;
  }
}
