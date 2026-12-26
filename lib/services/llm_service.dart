import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/constants.dart';
import '../core/device_utils.dart';
import '../core/local_llm.dart';
import '../core/llm_isolate.dart' if (dart.library.html) '../core/llm_isolate_web.dart';
import 'lora_training_service.dart';
import '../core/model_paths.dart';
import '../core/model_type.dart';
import '../models/wardrobe_item.dart';

/// 本地 LLM 推理服务（llama.cpp / llama_cpp_dart 封装）。
///
/// 职责：
/// - 单例 [LLMService.instance]，懒加载沙盒中的 GGUF 模型
///   （默认 `models/qwen2.5-1.5b-instruct-q4_k_m.gguf`）；
/// - **全部 FFI 计算在常驻 isolate 内完成**（见 [LlmIsolateClient]）：模型加载、
///   上下文初始化、提示词预填充、逐 token 解码、上下文清理、资源释放；
/// - [generate] 为统一文本生成入口：模型就绪走真实推理，**任何异常自动降级**
///   现有规则引擎（[LocalLlm.generate]，同样是 isolate 内的本地推理）；
/// - [generateWithModel] 供需要「成功/失败可区分」的调用方（如推荐引擎）使用，
///   不做降级，失败直接抛异常，由调用方决定兜底策略。
///
/// 隐私红线：推理全程端侧执行，零网络请求。
///
/// 版本说明：pub 上 `llama_cpp_dart` 0.9.x 仅有 dev 预发布（v1.0 重写、无 Llama
/// 类，且依赖 native-assets 构建钩子，本机离线无法构建）；**0.2.2 稳定版**正是
/// 本服务使用的 API（依赖全部纯 Dart，可离线解析）。
class LLMService {
  LLMService._();

  static final LLMService instance = LLMService._();

  /// 推理超时（加载与生成共用；超时按异常降级）。
  ///
  /// 1.5B 模型 CPU 推理 300 token 在低端机上可能超过 30s，故取 45s。
  Duration timeout = const Duration(seconds: 45);

  /// 最大生成 token 数（Qwen 1.5B 端侧建议 ≤512，控制首响与功耗）。
  int maxTokens = 384;

  /// 常驻 isolate 推理客户端（模型加载 / 推理 / 释放的完整生命周期）。
  final LlmIsolateClient _client = LlmIsolateClient();

  String? _lastError;

  /// 模型是否已加载并可用于推理。
  bool get isReady => _client.isLoaded;

  /// 当前加载的模型路径（未加载为 null）。
  String? get modelPath => _client.modelPath;

  /// 最近一次失败原因（加载 / 推理），用于设置页展示与调试。
  String? get lastError => _lastError ?? _client.lastError;

  /// 测试注入：自定义模型路径解析器（默认走 [ModelPaths] 统一解析）。
  Future<String?> Function()? modelPathResolver;

  /// 测试注入：自定义降级生成器（默认 [LocalLlm.generate] 规则推理）。
  Future<String> Function(String prompt)? fallbackGenerator;

  /// 当前登记的 LoRA 适配器路径（ensureLoaded 时刷新；null = 无）。
  ///
  /// 预留字段：llama_cpp_dart 0.2.2 未封装 adapter API，当前仅随
  /// [LlmEngineConfig.loraPath] 下发到 isolate（不消费）；库升级后生效。
  String? loraPath;

  // ==================== 引擎配置 ====================

  /// 构建推理引擎配置：依据设备能力自适应。
  ///
  /// - [n_ctx]：按模型档位（文件名中的参数规模）分档（0.5B→1024，3B→2048），
  ///   推荐场景足够，控制内存/显存占用；
  /// - [nThreads]：依据设备内存与核心数推导（[DeviceUtils.getRecommendedThreads]）；
  /// - [nGpuLayers]：低端设备关闭 GPU（纯 CPU，避免 OpenCL 初始化失败）；
  /// - temperature 取自注册表。
  LlmEngineConfig buildEngineConfig(String modelPath) {
    final Map<String, dynamic> params = ModelType.llm.config.loadParams;
    final double temperature =
        (params['temperature'] as num?)?.toDouble() ?? kDefaultTemperature;

    // 按模型档位确定上下文长度；未识别时退回默认。
    final String fileName = p.basename(modelPath);
    final int nCtx = DeviceUtils.getRecommendedContextLength(fileName);

    // 线程数按设备能力推导（低端机少开，高端机充分利用）。
    final int nThreads = DeviceUtils.getRecommendedThreads();

    // 低端设备关闭 GPU 加速（避免 OpenCL 初始化失败），高端也不强制 GPU。
    final int nGpuLayers = DeviceUtils.isLowEnd() ? 0 : 0;

    return LlmEngineConfig(
      modelPath: modelPath,
      nCtx: nCtx,
      // n_batch 不得超过 n_ctx，否则 llama.cpp 初始化失败。
      nBatch: nCtx < 512 ? nCtx : 512,
      nThreads: nThreads,
      nGpuLayers: nGpuLayers,
      maxTokens: maxTokens,
      temperature: temperature,
      topK: 40,
      topP: 0.9,
      penaltyRepeat: 1.1,
      loraPath: loraPath,
      libraryPath: LlmEngineConfig.defaultLibraryPath(),
    );
  }

  // ==================== 模型路径解析 ====================

  /// 解析 LLM 模型路径（统一入口）：开发模式路径 > 自定义路径 > 沙盒预置。
  Future<String?> _resolveModelPath() => ModelPaths.currentPath(ModelType.llm);

  // ==================== 加载 / 卸载 ====================

  /// 懒加载模型：解析路径 → 启动常驻 isolate 并加载 GGUF。
  ///
  /// - 模型不可用（无文件）：返回 false，不抛异常（规则引擎兜底）；
  /// - 加载失败 / 超时：记录 [lastError]，返回 false（规则引擎兜底）。
  Future<bool> ensureLoaded() async {
    if (_client.isLoaded) return true;
    // 刷新 LoRA 适配器登记（未导入为 null，不影响加载）。
    try {
      loraPath = await LoraTrainingService.instance.loraAdapterPath();
    } catch (_) {
      loraPath = null;
    }
    final String? path =
        await (modelPathResolver?.call() ?? _resolveModelPath());
    if (path == null) {
      _lastError = '未找到模型文件（沙盒 models/ 或开发模式路径）';
      return false;
    }
    return loadModel(path);
  }

  /// 加载指定模型文件（幂等：已加载同路径直接返回 true）。
  ///
  /// 已在 isolate 内完成：文件校验 → llama.cpp 后端初始化 → GGUF 加载 →
  /// 上下文与采样器初始化。主线程全程不阻塞。
  Future<bool> loadModel(String modelPath) async {
    if (_client.isLoaded && _client.modelPath == modelPath) return true;
    _lastError = null;

    // 先做文件校验：避免为此起一个注定失败的 isolate（原生库缺失 / 路径错误
    // 在宿主环境同样会走这条快速失败路径）。
    final File file = File(modelPath);
    if (!await file.exists() || await file.length() == 0) {
      _lastError = '模型文件不存在或为空：$modelPath';
      await _client.dispose();
      return false;
    }

    try {
      final bool ok = await _client
          .load(buildEngineConfig(modelPath))
          .timeout(timeout, onTimeout: () {
        _lastError = '模型加载超时（>${timeout.inSeconds}s）';
        return false;
      });
      if (!ok) {
        _lastError = _client.lastError ?? '模型加载失败';
        return false;
      }
      return true;
    } catch (e) {
      _lastError = '模型加载失败：$e';
      await _client.dispose();
      return false;
    }
  }

  /// 卸载模型：释放 llama.cpp 上下文与模型，并**终止 isolate**（结果回收）。
  Future<void> unloadModel() async {
    await _client.dispose();
  }

  // ==================== 推理 ====================

  /// 真实模型推理（**不降级**）：失败抛异常，供调用方自行兜底。
  ///
  /// 完整链路（全部在 isolate 内）：setPrompt（tokenize + prefill）→
  /// generateCompleteText（逐 token 解码）→ clear（上下文归零）。
  Future<String> generateWithModel(
    String prompt, {
    int? maxTokens,
  }) async {
    final LlmIsolateClient client = _client;
    if (!client.isLoaded) {
      throw const LlmInferenceException('模型未加载，无法推理');
    }
    try {
      final String text = await client
          .generate(prompt, maxTokens: maxTokens ?? 0)
          .timeout(timeout, onTimeout: () {
        throw LlmTimeoutException('推理超时（>${timeout.inSeconds}s）');
      });
      return text.trim();
    } catch (e) {
      _lastError = '推理失败：$e';
      rethrow;
    }
  }

  /// 统一文本生成入口（供 [ModelManager.runInference] 使用）。
  ///
  /// 模型就绪 → 真实 llama.cpp 推理；**任何异常自动降级规则引擎**
  /// （不抛异常、不中断调用方）。业务代码只需：
  /// `ModelManager.instance.runInference<String>(ModelType.llm, prompt)`。
  Future<String> generate(String prompt) async {
    if (_client.isLoaded) {
      try {
        return await generateWithModel(prompt);
      } catch (e) {
        _lastError = '推理异常，已降级规则引擎：$e';
        // 推理失败后释放引擎，避免损坏状态影响后续请求。
        await unloadModel();
      }
    }
    return _fallback(prompt);
  }

  /// 生成穿搭建议（旧接口，保留兼容）：构造 System Prompt 并走 [generate]。
  ///
  /// [userPrompt] 用户意图（如「今天穿什么」「换一套」）；[wardrobe] 衣橱单品
  /// （取前 5 件描述）。模型不可用时自动降级规则引擎。
  Future<String> generateRecommendation(
    String userPrompt,
    List<WardrobeItem> wardrobe,
  ) async {
    final String systemPrompt = buildSystemPrompt(userPrompt, wardrobe);
    if (_client.isLoaded) {
      try {
        // 走 ChatML 语义：System Prompt 作为系统指令，用户问题单独成轮。
        return await generateWithModel('$systemPrompt\n\n用户：$userPrompt');
      } catch (e) {
        _lastError = '推理异常，已降级规则引擎：$e';
        await unloadModel();
      }
    }
    return _fallback(systemPrompt);
  }

  /// 规则引擎兜底：走 [LocalLlm.generate]（isolate 规则推理，与推荐引擎低端
  /// 路径一致；prompt 内含 [CANDIDATES] / [OCCASION] 段，可被规则引擎解析）。
  Future<String> _fallback(String prompt) {
    final Future<String> Function(String prompt)? fb = fallbackGenerator;
    if (fb != null) return fb(prompt);
    return LocalLlm.instance.generate(prompt);
  }

  // ==================== Prompt 构建（可测试纯函数） ====================

  /// 构建 System Prompt：任务指令 + 衣橱前 5 件文本描述 + 输出约束。
  ///
  /// 文本描述用中文（与模型语料一致），包含分类 / 子分类 / 颜色 / 材质 /
  /// 版型 / 图案 / 季节，便于模型理解与组套。
  static String buildSystemPrompt(
    String userPrompt,
    List<WardrobeItem> wardrobe,
  ) {
    final List<String> lines = <String>[
      '你是一名专业的穿搭顾问，根据用户衣橱中的单品给出实用、协调的搭配建议。',
      '要求：从衣橱中挑选 2~4 件单品组成一套完整穿搭；回答用简洁中文，直接给出搭配方案与理由，不要输出 JSON。',
    ];
    if (wardrobe.isNotEmpty) {
      final List<WardrobeItem> top = wardrobe.take(5).toList();
      lines.add('用户衣橱中的单品（前 ${top.length} 件）：');
      for (int i = 0; i < top.length; i++) {
        final WardrobeItem it = top[i];
        lines.add('${i + 1}. ${_describeItem(it)}');
      }
    } else {
      lines.add('用户衣橱暂无单品，请给出通用穿搭建议。');
    }

    // 保留规则引擎可解析段（降级路径用）：候选 JSON + 场合。
    final List<Map<String, dynamic>> candidateJson = wardrobe
        .take(5)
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
    lines.add('[CANDIDATES]\n${_encodeCandidates(candidateJson)}\n[/CANDIDATES]');
    lines.add('[OCCASION]\n$userPrompt\n[/OCCASION]');
    return lines.join('\n');
  }

  /// 单品 → 中文描述（如「白色 棉质 T恤，修身，纯色，适合春夏」）。
  static String _describeItem(WardrobeItem it) {
    final String category = categoryLabel(it.category);
    final String sub =
        it.subcategory.isEmpty ? '' : subcategoryLabel(it.category, it.subcategory);
    final String color = it.color.isEmpty ? '' : it.color;
    final String material = it.material.isEmpty ? '' : it.material;
    final String fit = it.fit.isEmpty ? '' : fitLabel(it.fit);
    final String pattern = it.pattern.isEmpty ? '' : patternLabel(it.pattern);
    final String season = it.season.isEmpty ? '' : seasonLabel(it.season);

    final List<String> parts = <String>[
      if (color.isNotEmpty) color,
      if (material.isNotEmpty) material,
      if (sub.isNotEmpty) sub else category,
      if (fit.isNotEmpty) fit,
      if (pattern.isNotEmpty) pattern,
      if (season.isNotEmpty) '适合$season',
    ];
    return parts.join('，');
  }

  static String _encodeCandidates(List<Map<String, dynamic>> candidates) {
    // 保持与 LocalLlm 规则引擎的解析兼容（jsonDecode 可读）。
    final StringBuffer sb = StringBuffer('[');
    for (int i = 0; i < candidates.length; i++) {
      if (i > 0) sb.write(',');
      final Map<String, dynamic> c = candidates[i];
      sb.write('{"id":"${c['id']}","category":"${c['category']}",'
          '"subcategory":"${c['subcategory']}","color":"${c['color']}",'
          '"material":"${c['material']}","fit":"${c['fit']}",'
          '"pattern":"${c['pattern']}","season":"${c['season']}",'
          '"wear_count":${c['wear_count']}}');
    }
    sb.write(']');
    return sb.toString();
  }
}

/// 推理超时异常（与 dart:async 的 TimeoutException 区分，便于上层细化处理）。
class LlmTimeoutException implements Exception {
  final String message;

  const LlmTimeoutException(this.message);

  @override
  String toString() => message;
}
