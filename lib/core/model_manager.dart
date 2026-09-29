import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'database_helper.dart';
import 'device_utils.dart';
import 'local_llm.dart';
import 'model_backend.dart';
import 'model_config.dart';
import 'model_paths.dart';
import 'model_path_store.dart';
import 'model_type.dart';
import '../models/model_version.dart';
import '../services/llm_service.dart';

export 'model_type.dart' show ModelType;

/// 模型加载状态。
enum ModelLoadStatus {
  /// 未加载。
  idle,

  /// 加载中（[progress] 0~1）。
  loading,

  /// 已加载就绪。
  ready,

  /// 加载失败。
  error,
}

/// 单个模型的加载状态（不可变，便于 Riverpod 选择性刷新）。
class ModelLoadState {
  final ModelLoadStatus status;

  /// 加载进度 0~1（[status]==loading 时有效）。
  final double progress;

  /// 错误信息（[status]==error）。
  final String? error;

  const ModelLoadState({
    this.status = ModelLoadStatus.idle,
    this.progress = 0.0,
    this.error,
  });

  /// 是否已就绪可用。
  bool get loaded => status == ModelLoadStatus.ready;

  ModelLoadState copyWith({
    ModelLoadStatus? status,
    double? progress,
    String? error,
    bool clearError = false,
  }) {
    return ModelLoadState(
      status: status ?? this.status,
      progress: progress ?? this.progress,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// LLM 统一后端：路由到 [LLMService]（llama.cpp）或 [LocalLlm]（规则推理）。
class _LlmBackend extends ModelBackend {
  @override
  ModelType get type => ModelType.llm;

  @override
  bool get isLoaded => LLMService.instance.isReady;

  @override
  Future<bool> load(String path) async {
    // 优先真实 llama.cpp（LLMService）；失败由 LLMService 内部自动降级。
    return LLMService.instance.loadModel(path);
  }

  @override
  Future<T> run<T>(dynamic input) async {
    if (input is String) {
      return await LLMService.instance.generate(input) as T;
    }
    throw ArgumentError('llm 推理输入须为 String prompt，实际：'
        '${input.runtimeType}');
  }

  @override
  Future<void> unload() async {
    await LLMService.instance.unloadModel();
  }
}

/// 本地模型管理器（全局单例，统一模型接口的门面）。
///
/// **统一接口**（新业务代码一律走这三个方法，不依赖具体模型实现）：
/// - [loadModel]：按路径加载模型（并写入路径配置）；
/// - [runInference]：执行推理；
/// - [unloadModel]：卸载释放。
///
/// **路径配置化**：每类型当前路径存于 [ModelPathStore]（SharedPreferences），
/// 未配置走 [ModelPaths] 预置解析。替换自训练模型只需更新路径，业务零改动。
///
/// **兼容包装**：既有业务代码使用的 [ensureLlm] / [loadVision] /
/// [loadVoiceprint] / [unloadLlm] / [unloadVision] / [unloadVoiceprint]
/// 全部保留为薄包装，行为与语义不变（懒加载 / 空闲自动释放 / 低内存卸载）。
///
/// 隐私：所有模型端侧推理，加载与推理零网络（模型下载见
/// [ModelDownloadService]，端点默认空）。
class ModelManager extends ChangeNotifier with WidgetsBindingObserver {
  ModelManager._() {
    // 注册统一后端：llm → llama.cpp（LLMService，内部自动降级规则引擎）。
    registerBackend(_LlmBackend());
  }

  /// 全局唯一实例。
  static final ModelManager instance = ModelManager._();

  /// 各模型当前状态。
  final Map<ModelType, ModelLoadState> _states = <ModelType, ModelLoadState>{
    for (final ModelType t in ModelType.values)
      t: const ModelLoadState(),
  };

  /// 模型文件是否就绪（启动预检结果，仅检查存在性，不加载）。
  final Map<ModelType, bool> _available = <ModelType, bool>{
    for (final ModelType t in ModelType.values) t: false,
  };

  /// 统一后端注册表（业务代码只与 [ModelManager] 交互，不直接触碰）。
  final Map<ModelType, ModelBackend> _backends = <ModelType, ModelBackend>{};

  /// 视觉模型空闲自动卸载定时器。
  Timer? _visionIdleTimer;

  /// 是否已向 [WidgetsBinding] 注册内存压力观察者。
  bool _observerRegistered = false;

  /// 真实模型加载的**预算时长**（毫秒）：进度条按此预算平滑推进（上限 95%），
  /// 实际加载在常驻 isolate 内进行，完成时直接补到 100%。
  ///
  /// 1.5B GGUF（约 1GB，mmap）在中端机冷加载约 1~3s；预算偏保守，避免进度条
  /// 早早走完却仍在等待造成「卡住」的错觉。
  static const int _kLlmLoadBudgetMs = 1400;

  /// 视觉模型空闲多少毫秒后自动卸载（释放内存）。
  static const int _kVisionIdleMs = 30 * 1000;

  /// 读取某模型状态。
  ModelLoadState stateOf(ModelType type) => _states[type]!;

  /// 模型文件是否就绪（启动预检）。
  bool isAvailable(ModelType type) => _available[type] ?? false;

  /// 某类型是否已接入推理后端（未接入的 asr/tts/diffusion 走系统原生或提示）。
  bool hasBackend(ModelType type) => _backends.containsKey(type);

  /// 向 [WidgetsBinding] 注册内存压力观察者（应在 [WidgetsFlutterBinding]
  /// 初始化后调用，见 [main]）。
  void registerObserver() {
    if (_observerRegistered) return;
    final WidgetsBinding binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _observerRegistered = true;
  }

  /// 注册（或覆盖）某类型的统一推理后端。
  void registerBackend(ModelBackend backend) {
    _backends[backend.type] = backend;
  }

  void _update(ModelType type, ModelLoadState state) {
    _states[type] = state;
    notifyListeners();
  }

  // ==================== 统一模型接口（业务代码唯一入口） ====================

  /// 加载指定路径的模型文件（并写入 [ModelPathStore] 路径配置）。
  ///
  /// - 路径写入配置：后续 [runInference] 直接用该路径，替换自训练模型只需
  ///   换路径调用本方法；
  /// - 无对应后端（asr/tts 等）：做文件校验并标记状态（不抛异常）；
  /// - 加载失败：置 error 状态并返回 false（调用方可回退或触发回滚）。
  Future<bool> loadModel(ModelType type, String modelPath) async {
    if (_states[type]!.status == ModelLoadStatus.loading) return false;
    _update(type, const ModelLoadState(status: ModelLoadStatus.loading));
    await ModelPathStore.instance.setPath(type, modelPath);

    final ModelBackend? backend = _backends[type];
    try {
      final bool ok = backend != null
          ? await backend.load(modelPath)
          : await _validateFileOnly(type, modelPath);
      if (ok) {
        _update(type, const ModelLoadState(status: ModelLoadStatus.ready, progress: 1.0));
        return true;
      }
      _update(
        type,
        const ModelLoadState(status: ModelLoadStatus.error, error: '模型加载失败'),
      );
      return false;
    } catch (e) {
      _update(
        type,
        ModelLoadState(status: ModelLoadStatus.error, error: e.toString()),
      );
      return false;
    }
  }

  /// 统一推理入口：按类型路由到对应后端。
  ///
  /// [input] 与泛型 [T] 由各类型约定（如 llm → `String` prompt、返回
  /// `String`；后续 imageRecognition → `Uint8List` 图片、返回 `Map`）。
  /// 未接入后端（asr/tts/diffusion）抛出 [UnsupportedError]，业务代码应
  /// 先 [hasBackend] 判断或走系统原生能力。
  Future<T> runInference<T>(ModelType type, dynamic input) {
    final ModelBackend? backend = _backends[type];
    if (backend == null) {
      throw UnsupportedError('模型类型未接入推理后端：$type（'
          '${type.displayName}）');
    }
    return backend.run<T>(input);
  }

  /// 统一卸载：释放内存 / GPU 资源并重置状态。
  Future<void> unloadModel(ModelType type) async {
    await _backends[type]?.unload();
    if (type == ModelType.imageRecognition) {
      _visionIdleTimer?.cancel();
      _visionIdleTimer = null;
    }
    _update(type, const ModelLoadState());
  }

  /// 读取某类型**当前生效路径**（自定义优先，否则预置默认）。
  Future<String?> currentPathOf(ModelType type) => ModelPaths.currentPath(type);

  /// 某类型是否可用（有后端或未来可加载：llm/图像类/声纹/扩散）。
  static bool isModelTypeUsable(ModelType type) {
    switch (type) {
      case ModelType.llm:
      case ModelType.imageRecognition:
      case ModelType.segmentation:
      case ModelType.voiceprint:
      case ModelType.diffusion:
        return true;
      case ModelType.asr:
      case ModelType.tts:
      case ModelType.kws:
        // 当前走系统原生能力（speech_to_text / flutter_tts / 专用 KWS 服务）。
        return false;
    }
  }

  /// 文件校验式加载（无真实后端的类型：imageRecognition 等接入前仅验文件）。
  Future<bool> _validateFileOnly(ModelType type, String path) async {
    switch (type) {
      case ModelType.imageRecognition:
        return compute<String, bool>(_loadVisionInIsolate, path);
      case ModelType.voiceprint:
        return compute<String, bool>(_loadVoiceprintInIsolate, path);
      default:
        final File f = File(path);
        return f.existsSync() && f.lengthSync() > 0;
    }
  }

  // ==================== 模型版本记录 ====================

  /// 读取某类型当前生效的版本记录；无记录返回 null。
  Future<ModelVersion?> activeModelVersion(ModelType type) =>
      DatabaseHelper.instance.getModelVersion(type.name);

  /// 确保某类型有版本记录：无则写入预置版本（幂等，供启动预检调用）。
  ///
  /// 写入内容来自注册表（显示名 / 默认文件名 / 预置版）+ 当前生效路径。
  Future<void> ensureVersionRecord(ModelType type) async {
    final DatabaseHelper db = DatabaseHelper.instance;
    if (await db.getModelVersion(type.name) != null) return;
    final ModelConfig cfg = type.config;
    if (cfg.defaultFileName.isEmpty) return; // asr/tts：系统原生，无记录。
    final String? path = await currentPathOf(type);
    if (path == null) return;
    await db.upsertModelVersion(
      ModelVersion(
        modelType: type.name,
        versionLabel: cfg.defaultVersion,
        displayName: cfg.displayName,
        fileName: p.basename(path),
        filePath: path,
        source: 'preset',
        paramsJson: jsonEncode(cfg.loadParams),
        updatedAt: DateTime.now().toIso8601String(),
      ),
    );
  }

  // ==================== LLM（核心，懒加载于首次推荐） ====================

  /// 确保 LLM 模型已加载（懒加载入口，兼容包装，语义不变）。
  ///
  /// - 已加载：直接返回 true；
  /// - 加载中：返回 false（调用方可忽略或等待）；
  /// - 存在 GGUF 模型文件：经统一后端（[_LlmBackend] → [LLMService]）在**常驻
  ///   isolate** 内完成 llama.cpp 初始化与 GGUF 加载，期间回报进度（0→1）；
  /// - 无模型文件 / 加载失败：规则推理兜底（[LLMService.generate] 自动降级），
  ///   保证「首次推荐按需加载」语义且 UI 不阻塞。
  ///
  /// ⚠️ **自动选最优（2026-09-29）**：加载前先校验目标模型档位是否被本机
  /// 内存承受（[DeviceUtils.llmMinRamGb]，与 manifest min_ram_gb 同源）。
  /// 不达标 → 扫描沙盒全部 GGUF，自动改选「RAM 达标的最大档位」；无任何
  /// 达标模型 → 不加载，规则引擎兜底。否则 4GB 机加载 1.5B（1GB mmap）会
  /// 内存压力激增 → 华为 LMK 查杀 → 闪退/白屏（真机实测）。
  ///
  /// 返回是否可用于推理。
  Future<bool> ensureLlm() async {
    if (_states[ModelType.llm]!.loaded) return true;
    if (_states[ModelType.llm]!.status == ModelLoadStatus.loading) return false;

    _update(
      ModelType.llm,
      const ModelLoadState(status: ModelLoadStatus.loading, progress: 0.0),
    );

    final String? initial = await ModelPaths.currentPath(ModelType.llm);
    if (initial == null) {
      // 无真实模型：规则推理兜底，标记就绪（不占用额外内存）。
      _update(
        ModelType.llm,
        const ModelLoadState(status: ModelLoadStatus.ready, progress: 1.0),
      );
      return true;
    }

    // ⚠️ 内存门槛校验 + 自动改选可达标的最大档位。
    // 全部档位都不达标（如 3GB 机只有 1.5B）→ 放弃加载，规则引擎兜底。
    final String? resolved = await _downgradeIfNeeded(initial);
    if (resolved == null) {
      debugPrint('[LLM] 本机内存无任何可达标档位 → 跳过加载，规则引擎兜底');
      _update(
        ModelType.llm,
        const ModelLoadState(status: ModelLoadStatus.ready, progress: 1.0),
      );
      return true;
    }
    final String path = resolved;

    // 真实模型：交给统一后端（_LlmBackend → LLMService）在常驻 isolate 内加载
    // （llama.cpp 后端初始化 + GGUF 读取 + 上下文创建），主线程按预算平滑推进
    // 进度条，不阻塞交互。
    final Stopwatch sw = Stopwatch()..start();
    final Timer timer = Timer.periodic(
      const Duration(milliseconds: 60),
      (_) {
        final double p =
            (sw.elapsedMilliseconds / _kLlmLoadBudgetMs).clamp(0.0, 0.95);
        _update(ModelType.llm, ModelLoadState(status: ModelLoadStatus.loading, progress: p));
      },
    );
    try {
      final ModelBackend? backend = _backends[ModelType.llm];
      final bool ok = backend != null
          ? await backend.load(path)
          : await _validateFileOnly(ModelType.llm, path);
      if (ok) {
        // 同步 LocalLlm 状态（规则引擎侧标记，供旧接口与设置页读取）。
        await LocalLlm.instance.loadModel(path);
        _update(
          ModelType.llm,
          const ModelLoadState(status: ModelLoadStatus.ready, progress: 1.0),
        );
        return true;
      }
      // 加载失败：自动尝试更低档位（一次降级机会，避免反复失败）。
      final String? fallback = await _pickSmallerLlm(path);
      if (fallback != null) {
        final bool ok2 = backend != null
            ? await backend.load(fallback)
            : false;
        if (ok2) {
          await LocalLlm.instance.loadModel(fallback);
          _update(
            ModelType.llm,
            const ModelLoadState(status: ModelLoadStatus.ready, progress: 1.0),
          );
          return true;
        }
      }
      _update(
        ModelType.llm,
        const ModelLoadState(
          status: ModelLoadStatus.error,
          error: '模型加载失败',
        ),
      );
      return false;
    } catch (e) {
      _update(
        ModelType.llm,
        ModelLoadState(status: ModelLoadStatus.error, error: e.toString()),
      );
      return false;
    } finally {
      timer.cancel();
    }
  }

  /// 内存门槛校验：目标模型档位超出本机 RAM → 自动改选「已下载中 RAM 达标的
  /// 最大档位」。达标原样返回；无任何达标模型返回 null（规则引擎兜底）。
  Future<String?> _downgradeIfNeeded(String path) async {
    try {
      final double ramGb = await DeviceUtils.getRamGb();
      final double? paramsB =
          DeviceUtils.parseModelParamsB(p.basename(path));
      final double need = DeviceUtils.llmMinRamGb(paramsB);
      if (ramGb >= need) return path; // 达标：原样加载。
      debugPrint('[LLM] 内存门槛拦截：${p.basename(path)} 需 ${need}GB，'
          '本机 ${ramGb.toStringAsFixed(1)}GB → 自动改选更小档位');
      return await _pickBestLlmForRam(ramGb);
    } catch (_) {
      return path; // 检测异常：按原路径（保守不拦截）。
    }
  }

  /// 扫描沙盒全部 GGUF，返回「RAM 达标的最大参数档」的路径；无则 null。
  Future<String?> _pickBestLlmForRam(double ramGb) async {
    try {
      final Directory dir = await ModelPaths.modelsDirectory();
      if (!await dir.exists()) return null;
      final List<File> ggufs = (await dir.list().toList())
          .whereType<File>()
          .where((File f) =>
              p.extension(f.path).toLowerCase() == '.gguf')
          .toList();
      // 按参数规模降序（3b → 1.5b → 0.5b），未知档位排最后。
      int rank(File f) {
        final double? b = DeviceUtils.parseModelParamsB(p.basename(f.path));
        return b == null ? -1 : (b * 100).round();
      }

      ggufs.sort((File a, File b) => rank(b).compareTo(rank(a)));
      for (final File f in ggufs) {
        final double? b = DeviceUtils.parseModelParamsB(p.basename(f.path));
        if (ramGb >= DeviceUtils.llmMinRamGb(b)) return f.path;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// [failed] 加载失败时，找一个**严格更小**档位的已下载模型（一次降级机会）。
  Future<String?> _pickSmallerLlm(String failed) async {
    try {
      final double ramGb = await DeviceUtils.getRamGb();
      final Directory dir = await ModelPaths.modelsDirectory();
      if (!await dir.exists()) return null;
      final List<File> ggufs = (await dir.list().toList())
          .whereType<File>()
          .where((File f) =>
              p.extension(f.path).toLowerCase() == '.gguf' &&
              p.basename(f.path) != p.basename(failed))
          .toList();
      final int failedRank = (() {
        final double? b =
            DeviceUtils.parseModelParamsB(p.basename(failed));
        return b == null ? 1 << 30 : (b * 100).round();
      })();
      int rank(File f) {
        final double? b = DeviceUtils.parseModelParamsB(p.basename(f.path));
        return b == null ? -1 : (b * 100).round();
      }

      ggufs.sort((File a, File b) => rank(b).compareTo(rank(a)));
      for (final File f in ggufs) {
        if (rank(f) >= failedRank) continue; // 必须严格更小。
        final double? b = DeviceUtils.parseModelParamsB(p.basename(f.path));
        if (ramGb >= DeviceUtils.llmMinRamGb(b)) return f.path;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 卸载 LLM（释放显存 / 内存）；一般用于深度清理、内存压力降级或退出前。
  ///
  /// ⚠️ 必须同步复位 [LocalLlm] 的加载标记：真实引擎（LLMService isolate）
  /// 释放后，若 LocalLlm._loaded 仍为 true，设置页会显示假「已加载」，且
  /// 规则引擎降级判定失真（2026-09-29 内存压力自动卸载链路引入此同步）。
  Future<void> unloadLlm() async {
    await unloadModel(ModelType.llm);
    await LocalLlm.instance.unloadModel();
  }

  // ==================== 视觉模型（懒加载 + 空闲自动释放） ====================

  /// 确保视觉模型（识别 / 分割）已加载；不存在则返回 false。
  ///
  /// 加载成功后启动空闲定时器，[useVision] 每次调用刷新定时器，
  /// 超时自动 [unloadVision] 释放内存。
  Future<bool> loadVision() async {
    if (_states[ModelType.imageRecognition]!.loaded) {
      _refreshVisionIdle();
      return true;
    }
    if (_states[ModelType.imageRecognition]!.status == ModelLoadStatus.loading) {
      return false;
    }
    _update(
      ModelType.imageRecognition,
      const ModelLoadState(status: ModelLoadStatus.loading, progress: 0.0),
    );

    final String? path = await ModelPaths.currentPath(ModelType.imageRecognition);
    if (path == null) {
      // 未集成视觉模型：标记为不可用（非错误），调用方可回退到其他逻辑。
      _update(ModelType.imageRecognition, const ModelLoadState());
      return false;
    }
    try {
      final bool ok = await compute<String, bool>(_loadVisionInIsolate, path);
      if (ok) {
        _update(
          ModelType.imageRecognition,
          const ModelLoadState(status: ModelLoadStatus.ready, progress: 1.0),
        );
        _refreshVisionIdle();
        return true;
      }
      _update(
        ModelType.imageRecognition,
        const ModelLoadState(
          status: ModelLoadStatus.error,
          error: '视觉模型加载失败',
        ),
      );
      return false;
    } catch (e) {
      _update(
        ModelType.imageRecognition,
        ModelLoadState(status: ModelLoadStatus.error, error: e.toString()),
      );
      return false;
    }
  }

  /// 通知视觉模型刚刚被使用，重置空闲卸载定时器。
  void useVision() {
    if (_states[ModelType.imageRecognition]!.loaded) _refreshVisionIdle();
  }

  void _refreshVisionIdle() {
    _visionIdleTimer?.cancel();
    _visionIdleTimer = Timer(
      const Duration(milliseconds: _kVisionIdleMs),
      () {
        if (_states[ModelType.imageRecognition]!.loaded) unloadVision();
      },
    );
  }

  /// 卸载视觉模型，释放内存。
  Future<void> unloadVision() async {
    _visionIdleTimer?.cancel();
    _visionIdleTimer = null;
    // 接入真实 TFLite 时在此 dispose 解释器 / 释放张量。
    _update(ModelType.imageRecognition, const ModelLoadState());
  }

  // ==================== 声纹模型（仅语音锁定时加载） ====================

  /// 仅在语音锁定 / 声纹验证时调用：懒加载声纹模型；不存在返回 false。
  Future<bool> loadVoiceprint() async {
    if (_states[ModelType.voiceprint]!.loaded) return true;
    if (_states[ModelType.voiceprint]!.status == ModelLoadStatus.loading) {
      return false;
    }
    _update(
      ModelType.voiceprint,
      const ModelLoadState(status: ModelLoadStatus.loading, progress: 0.0),
    );

    final String? path = await ModelPaths.currentPath(ModelType.voiceprint);
    if (path == null) {
      _update(ModelType.voiceprint, const ModelLoadState());
      return false;
    }
    try {
      final bool ok = await compute<String, bool>(_loadVoiceprintInIsolate, path);
      if (ok) {
        _update(
          ModelType.voiceprint,
          const ModelLoadState(status: ModelLoadStatus.ready, progress: 1.0),
        );
        return true;
      }
      _update(
        ModelType.voiceprint,
        const ModelLoadState(
          status: ModelLoadStatus.error,
          error: '声纹模型加载失败',
        ),
      );
      return false;
    } catch (e) {
      _update(
        ModelType.voiceprint,
        ModelLoadState(status: ModelLoadStatus.error, error: e.toString()),
      );
      return false;
    }
  }

  /// 卸载声纹模型（验证完成后调用，释放内存）。
  Future<void> unloadVoiceprint() async {
    // 接入真实声纹模型时在此释放资源。
    _update(ModelType.voiceprint, const ModelLoadState());
  }

  // ==================== 系统低内存 / 释放 ====================

  @override
  void didHaveMemoryPressure() => onMemoryPressure();

  /// 低内存时释放非核心资源：
  /// - **卸载 LLM（2026-09-29 新增，自动降级核心）**：llama.cpp 常驻 isolate 的
  ///   1GB mmap + KV cache 是进程 RSS 大头。系统报内存压力时若继续持有，华为
  ///   LMK 会直接查杀进程 → 闪退；重开时内存仍紧张 → 启动慢/白屏（真机实测）。
  ///   此处主动 `unloadLlm` 释放（isolate 连同 native 内存一并回收），并在
  ///   [LocalLlm] 同步复位，下次推荐 [ensureLlm] 按当时内存状况重新选档；
  /// - 卸载视觉、声纹模型（非核心）；
  /// - 清空图片解码缓存（不可见图片立即释放，下次滚动按需重新解码）。
  void onMemoryPressure() {
    Future<void>(() async {
      if (_states[ModelType.llm]!.loaded) {
        await unloadLlm();
        debugPrint('[LLM] 内存压力 → 已自动卸载 LLM（降级规则引擎），'
            '下次推荐将按内存重新选档');
      }
      if (_states[ModelType.imageRecognition]!.loaded) await unloadVision();
      if (_states[ModelType.voiceprint]!.loaded) await unloadVoiceprint();
      // 释放不可见图片的解码缓存，缓解低端机 OOM。
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      notifyListeners();
    });
  }

  /// 主动释放非核心模型（如进入后台或低端设备模式）。
  Future<void> releaseNonCore() async => onMemoryPressure();

  // ==================== 启动预检（仅查存在性，不加载） ====================

  /// 启动时并行检查各模型文件是否存在（不加载），填充 [_available]，
  /// 并确保各类型有版本记录（无则写预置）。
  ///
  /// 失败静默处理（无模型文件属正常，规则推理 / 系统原生能力兜底）。
  Future<void> preflight() async {
    for (final ModelType type in ModelType.values) {
      try {
        final bool found = await ModelPaths.currentPath(type) != null;
        _available[type] = found;
        if (found) await ensureVersionRecord(type);
      } catch (_) {
        _available[type] = false;
      }
    }
    notifyListeners();
  }

  // 全局单例：生命周期与进程一致，不被 Riverpod ChangeNotifierProvider
  // 在 ProviderScope 卸载时销毁（否则报「used after being disposed」）。
  // 定时器随进程退出释放；低内存观察者由 registerObserver 幂等管理。
  @override
  // ignore: must_call_super
  void dispose() {}
}

/// Riverpod 提供者：暴露 [ModelManager] 以监听加载状态（驱动进度动画）。
final ChangeNotifierProvider<ModelManager> modelManagerProvider =
    ChangeNotifierProvider<ModelManager>((Ref ref) => ModelManager.instance);

// ==================== isolate 内执行（顶层静态，可 sendable） ====================

/// 视觉模型加载（isolate 内）：文件校验；真实场景在此加载 TFLite 解释器。
bool _loadVisionInIsolate(String path) {
  final File f = File(path);
  return f.existsSync() && f.lengthSync() > 0;
}

/// 声纹模型加载（isolate 内）：文件校验；真实场景在此加载声纹模型。
bool _loadVoiceprintInIsolate(String path) {
  final File f = File(path);
  return f.existsSync() && f.lengthSync() > 0;
}
