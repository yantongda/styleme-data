import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/body_shape.dart';
import 'package:styleme/core/llm_isolate.dart';
import 'package:styleme/core/llm_prompt.dart';
import 'package:styleme/core/model_backend.dart';
import 'package:styleme/core/model_manager.dart';
import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/user_profile.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/models/weather_info.dart';
import 'package:styleme/services/recommendation_engine.dart';

/// 构造候选单品（全部 clean + active，可通过规则过滤）。
///
/// `WardrobeItem.create` 会自动生成 UUID，而测试需要**可预期的 id**（LLM 输出
/// 里写死这些 id，才能验证「ID 校验 / 幻觉过滤 / 备选解析」）。`copyWith` 出于
/// 身份不可变的设计刻意不暴露 id，故此处直接用完整构造函数。
WardrobeItem item(
  String id,
  String category,
  String subcategory, {
  String color = '黑',
  String material = '',
  String season = 'all',
  int wearCount = 0,
}) {
  final DateTime now = DateTime.now();
  return WardrobeItem(
    id: id,
    name: id,
    category: category,
    subcategory: subcategory,
    color: color,
    material: material,
    season: season,
    wearCount: wearCount,
    createdAt: now,
    updatedAt: now,
  );
}

/// 伪造 LLM 后端：直接返回预置文本（或抛异常），用于验证「LLM 为主路径 +
/// 规则引擎为降级」的端到端链路，无需真实 GGUF 模型。
class _FakeLlmBackend extends ModelBackend {
  _FakeLlmBackend(this.response, {this.throwOnRun = false});

  final String response;
  final bool throwOnRun;

  String? lastPrompt;

  @override
  ModelType get type => ModelType.llm;

  @override
  bool get isLoaded => true;

  @override
  Future<bool> load(String path) async => true;

  @override
  Future<T> run<T>(dynamic input) async {
    lastPrompt = input is String ? input : input?.toString();
    if (throwOnRun) throw StateError('模拟推理失败（原生库缺失）');
    return response as T;
  }

  @override
  Future<void> unload() async {}
}

void main() {
  // ==================== 1. 天气结构化 ====================
  group('WeatherInfo 结构化解析', () {
    test('解析「中雨 20°C」：温度 20、状况中雨', () {
      final WeatherInfo w = WeatherInfo.fromText('中雨 20°C');
      expect(w.temperature, 20);
      expect(w.condition, '中雨');
      expect(w.temperatureBand, '温'); // 18~27 → 温
      expect(w.isPrecipitation, isTrue);
    });

    test('解析「晴 25°C 微风」：含风力', () {
      final WeatherInfo w = WeatherInfo.fromText('晴 25°C 微风');
      expect(w.temperature, 25);
      expect(w.condition, '晴');
      expect(w.wind, '微风');
      expect(w.temperatureBand, '温');
    });

    test('长词优先：「小雨」不被「雨」抢先', () {
      expect(WeatherInfo.fromText('小雨 12度').condition, '小雨');
      expect(WeatherInfo.fromText('雷阵雨 30℃').condition, '雷阵雨');
    });

    test('裸数字仅在合理气温范围内认定为温度', () {
      expect(WeatherInfo.fromText('晴 25').temperature, 25);
      // 2026 超出气温范围，不认定为温度。
      expect(WeatherInfo.fromText('编号2026的搭配').temperature, isNull);
    });

    test('toPromptLine 输出结构化一行；无信息时回退原文', () {
      expect(WeatherInfo.fromText('中雨 8°C').toPromptLine(),
          contains('8°C'));
      expect(WeatherInfo.fromText('中雨 8°C').toPromptLine(),
          contains('中雨'));
      expect(WeatherInfo.fromText('中雨 8°C').toPromptLine(),
          contains('体感冷'));
      expect(WeatherInfo.fromText('未知天气').toPromptLine(), '未知天气');
    });

    test('空文本：isEmpty 为真', () {
      expect(WeatherInfo.fromText('').isEmpty, isTrue);
    });
  });

  // ==================== 2. 体型推导 ====================
  group('BodyShape 体型推导', () {
    test('BMI 计算与分档', () {
      // 160cm / 50kg → BMI 19.5 → 标准
      expect(BodyShape.bmi(heightCm: 160, weightKg: 50)!.toStringAsFixed(1),
          '19.5');
      expect(BodyShape.bodyTypeOf(heightCm: 160, weightKg: 50), '标准');
      expect(BodyShape.bodyTypeOf(heightCm: 170, weightKg: 50), '偏瘦'); // 17.3
      expect(BodyShape.bodyTypeOf(heightCm: 160, weightKg: 65), '微胖'); // 25.4
      expect(BodyShape.bodyTypeOf(heightCm: 160, weightKg: 80), '丰满'); // 31.2
    });

    test('身形判定：梨型 / 苹果型 / 沙漏型 / 直筒型', () {
      expect(
        BodyShape.bodyShapeLabel(bust: 84, waist: 66, hip: 94),
        '梨型',
      );
      expect(
        BodyShape.bodyShapeLabel(bust: 94, waist: 76, hip: 86),
        '苹果型',
      );
      expect(
        BodyShape.bodyShapeLabel(bust: 90, waist: 64, hip: 92),
        '沙漏型',
      );
      expect(
        BodyShape.bodyShapeLabel(bust: 86, waist: 78, hip: 88),
        '直筒型',
      );
    });

    test('数据缺失返回空串（Prompt 中省略该片段）', () {
      expect(BodyShape.bodyTypeOf(heightCm: null, weightKg: 50), '');
      expect(BodyShape.bodyShapeLabel(bust: null, waist: 66, hip: 94), '');
      expect(BodyShape.describe(heightCm: null, weightKg: null), '');
    });

    test('describe 组合输出：标准身材(BMI 19.5)，梨型', () {
      final String text = BodyShape.describe(
        heightCm: 160,
        weightKg: 50,
        bust: 84,
        waist: 66,
        hip: 94,
      );
      expect(text, contains('标准身材(BMI 19.5)'));
      expect(text, contains('梨型'));
    });
  });

  // ==================== 3. 用户档案性别 / 年龄 ====================
  group('UserProfile 性别与年龄', () {
    UserProfile profileWithBirth(String birth) {
      final DateTime now = DateTime.now();
      return UserProfile(
        height: 165,
        weight: 52,
        gender: 'female',
        birthDate: birth,
        createdAt: now,
        updatedAt: now,
      );
    }

    test('年龄由生日推导', () {
      final DateTime now = DateTime.now();
      // 恰好 30 年前的今天。
      final String born30 =
          '${now.year - 30}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      expect(profileWithBirth(born30).age, 30);
      // 明天才过生日 → 少一岁。
      final DateTime tomorrow = now.add(const Duration(days: 1));
      final String bornTomorrow =
          '${tomorrow.year - 30}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}';
      expect(profileWithBirth(bornTomorrow).age, 29);
    });

    test('年龄区间：只输出 5 岁一档（隐私保护，不暴露精确生日）', () {
      final DateTime now = DateTime.now();
      final String born =
          '${now.year - 28}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      expect(profileWithBirth(born).ageBracket, '25-29岁');
    });

    test('未填写生日 / 格式非法：age 为 null，区间为空', () {
      expect(profileWithBirth('').age, isNull);
      expect(profileWithBirth('').ageBracket, '');
      expect(profileWithBirth('不是日期').age, isNull);
    });

    test('性别标签', () {
      expect(profileWithBirth('').genderLabelText, '女');
      final DateTime now = DateTime.now();
      expect(
        UserProfile(createdAt: now, updatedAt: now).genderLabelText,
        '未填写',
      );
    });

    test('toMap / fromMap 往返保留性别与生日', () {
      final DateTime now = DateTime.now();
      final UserProfile p = UserProfile(
        height: 170,
        weight: 60,
        gender: 'male',
        birthDate: '1990-05-20',
        createdAt: now,
        updatedAt: now,
      );
      final UserProfile back = UserProfile.fromMap(p.toMap());
      expect(back.gender, 'male');
      expect(back.birthDate, '1990-05-20');
      expect(back.genderLabelText, '男');
    });

    test('fromMap 兼容旧库（缺 gender / birth_date 列）', () {
      final UserProfile back = UserProfile.fromMap(<String, Object?>{
        'id': 1,
        'height': 160,
        'weight': 50,
        'skin_tone': 'warm',
        'hair_style': '',
        'style_preferences': '["通勤"]',
        'occasions': '[]',
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      });
      expect(back.gender, '');
      expect(back.birthDate, '');
      expect(back.age, isNull);
    });
  });

  // ==================== 4. 四段结构化 Prompt ====================
  group('LlmPrompt 四段结构化提示词', () {
    UserProfile profile() {
      final DateTime now = DateTime.now();
      return UserProfile(
        height: 165,
        weight: 52,
        bust: 86,
        waist: 66,
        hip: 90,
        skinTone: 'cool',
        hairStyle: '长发',
        stylePreferences: const <String>['通勤', '法式'],
        occasions: const <String>['上班', '约会'],
        gender: 'female',
        birthDate:
            '${now.year - 30}-01-01',
        createdAt: now,
        updatedAt: now,
      );
    }

    test('Prompt 含 PROFILE / WEATHER / OCCASION / WARDROBE / CANDIDATES 五段', () {
      final String prompt = LlmPrompt.buildOutfitPrompt(
        profile: profile(),
        candidates: <WardrobeItem>[item('t1', 'top', 'tshirt', color: '白')],
        weatherLine: '20°C，中雨，体感凉',
        occasion: '办公',
      );
      expect(prompt, contains('[PROFILE]'));
      expect(prompt, contains('[/PROFILE]'));
      expect(prompt, contains('[WEATHER]'));
      expect(prompt, contains('[/WEATHER]'));
      expect(prompt, contains('[OCCASION]'));
      expect(prompt, contains('[/OCCASION]'));
      expect(prompt, contains('[WARDROBE]'));
      expect(prompt, contains('[/WARDROBE]'));
      // CANDIDATES 段保留给规则降级路径解析。
      expect(prompt, contains('[CANDIDATES]'));
      expect(prompt, contains('[/CANDIDATES]'));
    });

    test('PROFILE 段包含性别 / 年龄区间 / 体型 / 风格偏好', () {
      final String section = LlmPrompt.buildProfileSection(profile());
      expect(section, contains('性别女'));
      expect(section, contains('年龄'));
      expect(section, contains('身高165cm'));
      expect(section, contains('体重52kg'));
      expect(section, contains('体型标准身材'));
      expect(section, contains('通勤/法式'));
      // 隐私：不得出现精确生日。
      expect(section, isNot(contains('birthDate')));
    });

    test('WARDROBE 段含单品 id 与中文描述', () {
      final String section = LlmPrompt.buildWardrobeSection(
        <WardrobeItem>[item('t1', 'top', 'tshirt', color: '白', material: '棉')],
      );
      expect(section, contains('t1'));
      expect(section, contains('白'));
      expect(section, contains('棉'));
    });

    test('候选超过上限时按分类轮转截断（保证各品类均有代表）', () {
      final List<WardrobeItem> many = <WardrobeItem>[
        for (int i = 0; i < 10; i++) item('t$i', 'top', 'tshirt'),
        for (int i = 0; i < 10; i++) item('b$i', 'bottom', 'trousers'),
        for (int i = 0; i < 10; i++) item('s$i', 'shoes', 'sneakers'),
      ];
      final List<WardrobeItem> picked = LlmPrompt.truncateCandidates(many);
      expect(picked.length, LlmPrompt.kMaxPromptCandidates);
      // 轮转取样：三个分类都应有代表。
      final Set<String> cats =
          picked.map((WardrobeItem e) => e.category).toSet();
      expect(cats, containsAll(<String>['top', 'bottom', 'shoes']));
    });

    test('候选未超上限时原样返回', () {
      final List<WardrobeItem> few =
          <WardrobeItem>[item('t1', 'top', 'tshirt')];
      expect(LlmPrompt.truncateCandidates(few), same(few));
    });
  });

  // ==================== 5. JSON 解析与校验 ====================
  group('推荐结果 JSON 解析与校验', () {
    final List<WardrobeItem> wardrobe = <WardrobeItem>[
      item('t1', 'top', 'shirt', color: '白'),
      item('b1', 'bottom', 'trousers', color: '黑'),
      item('o1', 'outer', 'jacket', color: '灰'),
      item('s1', 'shoes', 'sneakers', color: '白'),
    ];

    test('解析标准输出：搭配 + 理由 + 语音 + 备选方案', () {
      const String raw = '{"outfits":[{"items":["t1","b1","s1"],'
          '"reason":"白衬衫配黑裤，通勤干练",'
          '"voice_text":"白衬衫配黑西裤，清爽干练",'
          '"alternatives":[{"items":["t1","b1","o1"],"reason":"加件灰外套更保暖"}]'
          '}]}';
      final List<Outfit> outfits =
          RecommendationEngine.parseOutfits(raw, wardrobe);
      expect(outfits.length, 1);
      expect(
        outfits.first.items.map((OutfitItem e) => e.itemId).toList(),
        <String>['t1', 'b1', 's1'],
      );
      expect(outfits.first.reason, '白衬衫配黑裤，通勤干练');
      expect(outfits.first.voiceText, '白衬衫配黑西裤，清爽干练');
      expect(outfits.first.items.every((OutfitItem e) => e.item != null), isTrue);
      // 备选方案
      expect(outfits.first.alternatives.length, 1);
      expect(
        outfits.first.alternatives.first.items
            .map((OutfitItem e) => e.itemId)
            .toList(),
        <String>['t1', 'b1', 'o1'],
      );
      expect(outfits.first.alternatives.first.reason, '加件灰外套更保暖');
    });

    test('剥掉 ```json 包裹与前后缀解释文字', () {
      const String raw = '好的，这是推荐结果：\n```json\n'
          '{"outfits":[{"items":["t1","b1"],"reason":"简洁","voice_text":"简洁"}]}'
          '\n```\n希望你喜欢！';
      final List<Outfit> outfits =
          RecommendationEngine.parseOutfits(raw, wardrobe);
      expect(outfits.length, 1);
      expect(outfits.first.reason, '简洁');
    });

    test('输出被截断（JSON 不完整）→ 抛解析异常，由引擎捕获后降级', () {
      const String raw = '{"outfits":[{"items":["t1","b1"],"reason":"半截"';
      expect(
        () => RecommendationEngine.parseOutfits(raw, wardrobe),
        throwsA(isA<RecommendationException>()),
      );
    });

    test('模型幻觉：非法单品 ID 被丢弃', () {
      const String raw = '{"outfits":[{"items":["t1","不存在的id","b1"],'
          '"reason":"测试","voice_text":"测试"}]}';
      final List<Outfit> outfits =
          RecommendationEngine.parseOutfits(raw, wardrobe);
      expect(outfits.length, 1);
      expect(
        outfits.first.items.map((OutfitItem e) => e.itemId).toList(),
        <String>['t1', 'b1'],
      );
    });

    test('全部 ID 非法 → 空结果（触发规则降级）', () {
      const String raw =
          '{"outfits":[{"items":["x1","x2"],"reason":"幻觉","voice_text":"幻觉"}]}';
      expect(RecommendationEngine.parseOutfits(raw, wardrobe), isEmpty);
    });

    test('单套超过 4 件时截断为 4 件', () {
      const String raw = '{"outfits":[{"items":["t1","b1","o1","s1","t1","b1"],'
          '"reason":"超量","voice_text":"超量"}]}';
      final List<Outfit> outfits =
          RecommendationEngine.parseOutfits(raw, wardrobe);
      expect(outfits.first.items.length, 4);
    });

    test('缺失 voice_text：由单品描述自动补全（保证语音可播报）', () {
      const String raw =
          '{"outfits":[{"items":["t1","b1"],"reason":"简洁大方"}]}';
      final List<Outfit> outfits =
          RecommendationEngine.parseOutfits(raw, wardrobe);
      expect(outfits.first.voiceText, isNotEmpty);
      expect(outfits.first.voiceText.length, lessThanOrEqualTo(50));
    });

    test('voice_text 超 50 字被截断', () {
      final String long = '搭' * 80;
      final String raw = '{"outfits":[{"items":["t1","b1"],"reason":"r",'
          '"voice_text":"$long"}]}';
      final List<Outfit> outfits =
          RecommendationEngine.parseOutfits(raw, wardrobe);
      expect(outfits.first.voiceText.length, 50);
    });

    test('备选与主推完全相同 → 丢弃该备选', () {
      const String raw = '{"outfits":[{"items":["t1","b1"],"reason":"r",'
          '"voice_text":"v","alternatives":[{"items":["t1","b1"],"reason":"无变化"}]}]}';
      final List<Outfit> outfits =
          RecommendationEngine.parseOutfits(raw, wardrobe);
      expect(outfits.first.alternatives, isEmpty);
    });

    test('备选最多保留 2 条', () {
      const String raw = '{"outfits":[{"items":["t1","b1"],"reason":"r",'
          '"voice_text":"v","alternatives":['
          '{"items":["t1","o1"],"reason":"a"},'
          '{"items":["t1","s1"],"reason":"b"},'
          '{"items":["b1","s1"],"reason":"c"}]}]}';
      final List<Outfit> outfits =
          RecommendationEngine.parseOutfits(raw, wardrobe);
      expect(outfits.first.alternatives.length, 2);
    });

    test('extractJson 括号配平：跳过字符串内的花括号', () {
      const String raw = '前缀 {"a":"{不是真的}","outfits":[]} 后缀';
      expect(RecommendationEngine.extractJson(raw),
          '{"a":"{不是真的}","outfits":[]}');
    });
  });

  // ==================== 6. Isolate 推理管道生命周期 ====================
  //
  // 用「加载一个不存在的模型」验证管道本身（spawn / 握手 / 命令派发 /
  // 错误回传 / 释放），无需真实 GGUF：宿主环境无 libllama 符号，原生调用
  // 会抛可捕获的 ArgumentError，worker 捕获后回传 error 事件。
  group('LlmIsolate 推理管道生命周期', () {
    test('加载失败时回传错误并回收 isolate（不挂起调用方）', () async {
      final LlmIsolateClient client = LlmIsolateClient();
      final bool ok = await client
          .load(
            const LlmEngineConfig(
              modelPath: 'C:/nonexistent/qwen2.5-1.5b-instruct-q4_k_m.gguf',
              libraryPath: null,
            ),
          )
          .timeout(const Duration(seconds: 20), onTimeout: () => false);

      expect(ok, isFalse, reason: '不存在的模型文件必须加载失败');
      expect(client.isLoaded, isFalse);
      expect(client.lastError, isNotNull);
      // 失败后未完成请求不得挂起：generate 立即抛异常。
      await expectLater(
        client.generate('测试'),
        throwsA(isA<LlmInferenceException>()),
      );
      // dispose 幂等。
      await client.dispose();
      await client.dispose();
      expect(client.isLoaded, isFalse);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('引擎配置：n_batch 不超过 n_ctx', () {
      // 上下文小于 512 时，批大小应被压到上下文大小（否则 llama.cpp 初始化失败）。
      const LlmEngineConfig cfg = LlmEngineConfig(
        modelPath: 'x.gguf',
        nCtx: 1024,
      );
      expect(cfg.nBatch, lessThanOrEqualTo(cfg.nCtx));
      final LlmEngineConfig small = cfg.copyWith(nCtx: 256);
      expect(small.nCtx, 256);
    });
  });

  // ==================== 7. 端到端：LLM 主路径 + 规则降级 ====================
  //
  // 注意：以下用例会向 ModelManager 注册伪造后端（全局单例），故放在最后，
  // 且每个用例都重新注册，避免相互干扰。
  group('推荐引擎端到端（伪造 LLM 后端）', () {
    final List<WardrobeItem> wardrobe = <WardrobeItem>[
      item('t1', 'top', 'shirt', color: '白'),
      item('t2', 'top', 'tshirt', color: '蓝'),
      item('b1', 'bottom', 'trousers', color: '黑'),
      item('o1', 'outer', 'jacket', color: '灰'),
      item('s1', 'shoes', 'sneakers', color: '白'),
    ];

    final UserProfile profile = UserProfile.initial();

    test('LLM 结果作为主推荐来源（含备选方案）', () async {
      final _FakeLlmBackend backend = _FakeLlmBackend(
        '{"outfits":[{"items":["t2","b1","s1"],"reason":"蓝色T恤配黑裤，休闲通勤",'
        '"voice_text":"蓝T恤配黑裤，清爽利落",'
        '"alternatives":[{"items":["t1","b1","o1"],"reason":"换衬衫加外套更正式"}]}]}',
      );
      ModelManager.instance.registerBackend(backend);

      final List<Outfit> outfits =
          await RecommendationEngine.instance.recommend(
        RecommendationRequest(
          profile: profile,
          weather: '晴 25°C',
          occasion: '通勤',
          wardrobe: wardrobe,
        ),
      );

      expect(outfits, isNotEmpty);
      // 主路径采用 LLM 输出（t2 而非规则组套的首选）。
      expect(
        outfits.first.items.map((OutfitItem e) => e.itemId).toList(),
        <String>['t2', 'b1', 's1'],
      );
      expect(outfits.first.alternatives, isNotEmpty);
      expect(
        outfits.first.alternatives.first.items
            .map((OutfitItem e) => e.itemId)
            .toList(),
        <String>['t1', 'b1', 'o1'],
      );
      // 送入模型的 Prompt 必须是四段结构化版本。
      expect(backend.lastPrompt, contains('[PROFILE]'));
      expect(backend.lastPrompt, contains('[WEATHER]'));
      expect(backend.lastPrompt, contains('[OCCASION]'));
      expect(backend.lastPrompt, contains('[WARDROBE]'));
      expect(backend.lastPrompt, contains('25°C'));
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('LLM 推理抛异常 → 自动降级规则引擎（结果非空）', () async {
      ModelManager.instance
          .registerBackend(_FakeLlmBackend('', throwOnRun: true));

      final List<Outfit> outfits =
          await RecommendationEngine.instance.recommend(
        RecommendationRequest(
          profile: profile,
          weather: '晴 25°C',
          occasion: '日常',
          wardrobe: wardrobe,
        ),
      );
      expect(outfits, isNotEmpty);
      expect(RecommendationEngine.instance.lastError, isNotNull);
      for (final Outfit o in outfits) {
        expect(o.items, isNotEmpty);
        expect(o.reason, isNotEmpty);
        expect(o.voiceText, isNotEmpty);
      }
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('LLM 输出全为非法单品 ID → 降级规则引擎', () async {
      ModelManager.instance.registerBackend(
        _FakeLlmBackend(
          '{"outfits":[{"items":["幻觉1","幻觉2"],"reason":"幻觉","voice_text":"幻觉"}]}',
        ),
      );

      final List<Outfit> outfits =
          await RecommendationEngine.instance.recommend(
        RecommendationRequest(
          profile: profile,
          weather: '晴 25°C',
          occasion: '日常',
          wardrobe: wardrobe,
        ),
      );
      expect(outfits, isNotEmpty);
      final Set<String> validIds =
          wardrobe.map((WardrobeItem e) => e.id).toSet();
      for (final Outfit o in outfits) {
        for (final OutfitItem e in o.items) {
          expect(validIds, contains(e.itemId));
        }
      }
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('LLM 输出非 JSON（纯文本）→ 降级规则引擎', () async {
      ModelManager.instance.registerBackend(
        _FakeLlmBackend('今天适合穿得清爽一些，建议白衬衫配黑裤。'),
      );

      final List<Outfit> outfits =
          await RecommendationEngine.instance.recommend(
        RecommendationRequest(
          profile: profile,
          weather: '晴 25°C',
          occasion: '日常',
          wardrobe: wardrobe,
        ),
      );
      expect(outfits, isNotEmpty);
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('buildPrompt 对外可用且含结构化天气', () async {
      final String prompt = RecommendationEngine.buildPrompt(
        RecommendationRequest(
          profile: profile,
          weather: '中雨 20°C',
          occasion: '办公',
          wardrobe: wardrobe,
        ),
        wardrobe,
      );
      expect(prompt, contains('[PROFILE]'));
      expect(prompt, contains('[WEATHER]'));
      expect(prompt, contains('中雨'));
      expect(prompt, contains('[OCCASION]'));
      expect(prompt, contains('办公'));
    });
  });
}
