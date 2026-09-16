import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'constants.dart';
import 'model_paths.dart';
import 'model_type.dart';

/// LLM 推理后端。
///
/// - [cpu]：纯 CPU 推理（默认，兼容性最好）。
/// - [vulkan]：llama.cpp 的 Vulkan 后端（Android / Windows 上启用 GPU 加速）。
/// - [metal]：Apple 平台 Metal 后端（iOS / macOS 启用 GPU 加速）。
/// - [coreml]：Apple 平台 Core ML 委托（部分量化模型可走 NPU）。
///
/// 当前离线构建环境未引入 llama_cpp_dart，后端仅作配置占位；接入真实模型时
/// 在 [loadModel] 中按此枚举选择对应原生后端以启用 GPU 加速。
enum LlmBackend { cpu, vulkan, metal, coreml }

/// 默认上下文长度（token 数）。
///
/// 较小的上下文（1024）可显著减少首 token 前的 prefill 计算量，降低首响延迟。
/// 接入 llama_cpp_dart 后作为 `n_ctx` 传入；规则推理无需上下文，仅作配置保留。
const int kLlmContextTokens = 1024;

/// 默认采样温度（0.7）。
///
/// 推荐场景需要一定的随机性（「换一套」多样性）但不过度发散；
/// 接入 llama_cpp_dart 后作为 `temperature` 采样参数传入。
const double kDefaultTemperature = 0.7;

/// 本地 LLM 推理封装（**规则推理 / 降级引擎**）。
///
/// **职责边界（重要）**：
/// - 真实 GGUF 推理由 `LLMService`（llama.cpp，常驻 isolate）承担，业务代码经
///   [ModelManager.runInference] 调用；
/// - 本类是**降级底座**：无模型文件、模型加载失败、推理异常时接管，在后台
///   isolate 内用确定性规则组套，输出与 LLM **同构**的 JSON
///   （`{"outfits":[{"items":[...],"reason":...,"voice_text":...}]}`），
///   使上层解析逻辑对两条路径完全一致。
///
/// **隐私**：所有推理均在端侧完成，绝不触发任何网络请求，输入输出不出设备。
///
/// **模型策略**：
/// - 模型文件约定存放于应用沙盒 `models/` 目录（[kModelsDir]），默认
///   `qwen2.5-1.5b-instruct-q4_k_m.gguf`，可由设置页下载或手动导入；
/// - [loadModel] 记录当前模型路径与加载状态（供设置页与规则引擎读取），
///   真实推理实例的创建在 `LLMService` 中完成。
class LocalLlm {
  LocalLlm._();

  static final LocalLlm instance = LocalLlm._();

  bool _loaded = false;
  String? _modelPath;

  /// 推理后端（默认 CPU；接入真实原生库后可在 [loadModel] 中按平台选择
  /// Vulkan / Metal 启用 GPU 加速）。
  LlmBackend backend = LlmBackend.cpu;

  /// 上下文长度（token 数），见 [kLlmContextTokens]。
  int contextTokens = kLlmContextTokens;

  /// 采样温度，见 [kDefaultTemperature]（0.7）。
  ///
  /// 接入 llama_cpp_dart 后作为 `temperature` 传入采样器；规则推理不采样，
  /// 该值仅作配置保留（供设置页展示 / 未来真实模型透传）。
  double temperature = kDefaultTemperature;

  /// 模型是否已加载（加载后 generate 走真实模型路径；否则走规则推理）。
  bool get isLoaded => _loaded;

  /// 当前模型路径（未加载为 null）。
  String? get modelPath => _modelPath;

  /// 沙盒 models/ 目录（不存在则创建）。
  ///
  /// 统一走 [ModelPaths.modelsDirectory]（单一来源；测试可注入临时目录）。
  Future<Directory> modelsDirectory() => ModelPaths.modelsDirectory();

  /// 解析 LLM 模型路径（**统一入口**，兼容原语义）：自定义路径优先
  /// （[ModelPathStore]，自训练替换只需更新路径），否则预置默认。
  ///
  /// 预置解析：优先精确匹配 [kLlmModelFileName]
  /// （qwen2.5-1.5b-instruct-q4_k_m.gguf），未找到则回退目录下任意 `.gguf`；
  /// 目录不存在或无模型文件返回 null。
  Future<String?> defaultModelPath() => ModelPaths.currentPath(ModelType.llm);

  /// 懒加载默认模型：解析 [defaultModelPath] 并加载；无模型文件返回 false
  /// （调用方回退规则推理）。
  Future<bool> loadDefaultModel() async {
    final String? path = await defaultModelPath();
    if (path == null) return false;
    return loadModel(path);
  }

  /// 加载本地模型（文件校验 + 状态管理；llama_cpp_dart 接入后在此创建
  /// LlamaCpp 实例并加载 GGUF，按 [backend] 选择 Vulkan / Metal 后端）。
  Future<bool> loadModel(String modelPath) async {
    final File f = File(modelPath);
    if (!await f.exists()) return false;
    _modelPath = modelPath;
    _loaded = true;
    return true;
  }

  /// 卸载模型，释放内存。
  Future<void> unloadModel() async {
    _loaded = false;
    _modelPath = null;
  }

  /// 文本生成（**不阻塞 UI**）：在后台 isolate 中执行。
  ///
  /// [prompt] 为纯字符串（可跨 isolate 发送）；返回生成文本。
  /// [temperature] 覆盖默认采样温度（默认 [temperature] 字段 = 0.7），
  /// 接入 llama_cpp_dart 后透传给采样器；规则推理忽略该参数。
  Future<String> generate(String prompt, {double? temperature}) {
    // 记录本次采样温度（供调试 / 统计；真实模型实现中透传给采样器）。
    _lastGenerateTemperature = temperature ?? this.temperature;
    return Isolate.run<String>(() => _generateInIsolate(prompt));
  }

  /// 最近一次 [generate] 使用的采样温度（默认 0.7）。
  double _lastGenerateTemperature = kDefaultTemperature;
  double get lastGenerateTemperature => _lastGenerateTemperature;

  // ==================== isolate 内执行（顶层静态，可 sendable） ====================

  /// 在 isolate 中执行的生成逻辑（当前为本地规则推理）。
  ///
  /// 从 prompt 的 `[CANDIDATES]...[/CANDIDATES]` 段提取候选单品 JSON，
  /// 按分类确定性组套，输出与 LLM 约定的 JSON：
  /// `{"outfits":[{"items":["id1","id2"],"reason":"...","voice_text":"..."}]}`
  static String _generateInIsolate(String prompt) {
    // 模拟端侧推理耗时（真实模型同样需要，保持异步契约）。
    final Stopwatch sw = Stopwatch()..start();
    final List<Map<String, dynamic>> candidates = _extractCandidates(prompt);
    final String occasion = _extractSection(prompt, 'OCCASION') ?? '日常';
    // 以 prompt 内容为种子，保证「换一套」能产出不同组合且结果可复现。
    final int seed = prompt.hashCode;

    final List<Map<String, dynamic>> outfits = buildRuleOutfits(
      candidates,
      occasion: occasion,
      seed: seed,
    );

    // 推理耗时下限 300ms，让 UI 能稳定展示加载态。
    final int elapsed = sw.elapsedMilliseconds;
    if (elapsed < 300) {
      sleep(Duration(milliseconds: 300 - elapsed));
    }
    return jsonEncode(<String, dynamic>{'outfits': outfits});
  }

  /// 从 prompt 提取 `[CANDIDATES]...[/CANDIDATES]` 并解析为 JSON 数组。
  static List<Map<String, dynamic>> _extractCandidates(String prompt) {
    final String? raw = _extractSection(prompt, 'CANDIDATES');
    if (raw == null) return const <Map<String, dynamic>>[];
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      }
    } catch (_) {
      // 解析失败回退空候选。
    }
    return const <Map<String, dynamic>>[];
  }

  /// 提取 `[TAG]...[/TAG]` 段内容。
  static String? _extractSection(String prompt, String tag) {
    final RegExp exp = RegExp(
      r'\[' + tag + r'\]([\s\S]*?)\[/' + tag + r'\]',
    );
    final RegExpMatch? m = exp.firstMatch(prompt);
    return m?.group(1)?.trim();
  }

  /// 确定性组套：按分类池轮转取件，产出至多 3 套推荐。
  ///
  /// 不强制「上+下」齐全：只要候选含 ≥2 个分类即组套（每套 2-4 件、
  /// 分类不重复），避免规则过滤后某分类缺失导致空推荐。
  ///
  /// 对外公开：低端设备降级（[RecommendationEngine] 跳过 LLM 时）直接复用
  /// 同一套规则组套逻辑生成模板文案，保证降级结果与正常路径一致。
  static List<Map<String, dynamic>> buildRuleOutfits(
    List<Map<String, dynamic>> candidates, {
    required String occasion,
    required int seed,
  }) {
    if (candidates.isEmpty) {
      return const <Map<String, dynamic>>[];
    }

    // 按分类优先级分组：上装 > 下装 > 外套 > 鞋 > 配饰。
    final List<Map<String, dynamic>> topPool =
        _pickPool(candidates, 'top', seed);
    final List<Map<String, dynamic>> bottomPool =
        _pickPool(candidates, 'bottom', seed);
    final List<Map<String, dynamic>> outerPool =
        _pickPool(candidates, 'outer', seed);
    final List<Map<String, dynamic>> shoesPool =
        _pickPool(candidates, 'shoes', seed);
    final List<Map<String, dynamic>> accPool =
        _pickPool(candidates, 'accessory', seed);

    final List<List<Map<String, dynamic>>> nonEmpty =
        <List<Map<String, dynamic>>>[
      topPool,
      bottomPool,
      outerPool,
      shoesPool,
      accPool,
    ].where((List<Map<String, dynamic>> l) => l.isNotEmpty).toList();
    if (nonEmpty.length < 2) return const <Map<String, dynamic>>[];

    final List<Map<String, dynamic>> outfits = <Map<String, dynamic>>[];
    final Set<String> usedKeys = <String>{};

    // 轮转取件：第 r 套取每池第 r 件（不足则取第 1 件），实现「换一套」多样性。
    for (int r = 0; r < 3; r++) {
      final List<Map<String, dynamic>> plan = <Map<String, dynamic>>[];
      for (final List<Map<String, dynamic>> pool in nonEmpty.take(4)) {
        final Map<String, dynamic> pick =
            pool.length > r ? pool[r] : pool.first;
        final String id = (pick['id'] as String?) ?? '';
        if (id.isEmpty) continue;
        if (plan.any((Map<String, dynamic> e) => e['id'] == id)) continue;
        plan.add(pick);
      }
      if (plan.isEmpty) continue;

      // 与已生成的组合完全一致则跳过（避免重复套）。
      final String key =
          plan.map((Map<String, dynamic> e) => e['id']).join(',');
      if (!usedKeys.add(key)) continue;

      final List<String> itemIds = <String>[];
      final List<String> labels = <String>[];
      for (final Map<String, dynamic> c in plan) {
        final String id = (c['id'] as String?) ?? '';
        itemIds.add(id);
        final String color = (c['color'] as String?) ?? '';
        final String sub = (c['subcategory'] as String?) ?? '';
        labels.add('$color$sub');
      }
      final String summary = labels.isEmpty ? '搭配' : labels.join(' + ');
      final String reason = '$occasion 场景：$summary，整体协调又实用。';
      String voiceText = '推荐你穿$summary，适合$occasion。';
      if (voiceText.length > 50) voiceText = voiceText.substring(0, 50);
      outfits.add(<String, dynamic>{
        'items': itemIds,
        'reason': reason,
        'voice_text': voiceText,
      });
      if (outfits.length >= 3) break;
    }

    return outfits;
  }

  /// 按分类取出（以 [seed] 打乱保证「换一套」多样性且结果可复现）。
  static List<Map<String, dynamic>> _pickPool(
    List<Map<String, dynamic>> candidates,
    String category,
    int seed,
  ) {
    final List<Map<String, dynamic>> list = candidates
        .where((Map<String, dynamic> c) => c['category'] == category)
        .toList();
    list.shuffle(Random(seed));
    return list;
  }
}
