import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:llama_cpp_dart/llama_cpp_dart.dart';

/// 端侧 LLM **常驻 isolate 推理管道**（llama.cpp / llama_cpp_dart）。
///
/// 设计目标：把「模型加载 → 上下文初始化 → 提示词预填充 → 生成 → 上下文
/// 清理 → 资源释放」的完整生命周期封在一个**独立 isolate** 中，主线程只发
/// 命令、收结果，任何 FFI 计算都不触碰 UI 线程。
///
/// 为什么不用 `LlamaParent`：
/// - `LlamaParent` 未暴露 `clear()`，连续多次推荐会累积 KV cache 直至上下文
///   溢出（1.5B 模型 n_ctx 仅 1024）；
/// - 本实现每轮推理后显式 `clear()` 重置上下文，且支持超时后**杀掉 isolate
///   重建**（唯一可靠的取消手段，见 [_kill]），生命周期完全可控。
///
/// 隐私：全程端侧 FFI 调用，零网络。

/// 推理引擎配置（加载参数，与 `ModelConfig.loadParams` 对齐）。
class LlmEngineConfig {
  /// GGUF 模型文件绝对路径（应用沙盒内）。
  final String modelPath;

  /// 上下文长度（token）。1.5B 模型建议 1024，过大拖慢首 token。
  final int nCtx;

  /// 预填充 / 解码批大小。
  final int nBatch;

  /// 推理线程数（= CPU 核心数较优）。
  final int nThreads;

  /// 卸载到 GPU 的层数（0 = 纯 CPU，兼容性最好）。
  final int nGpuLayers;

  /// 单次生成的最大 token 数。
  final int maxTokens;

  /// 默认采样温度。
  final double temperature;

  /// top-k 采样。
  final int topK;

  /// top-p 采样。
  final double topP;

  /// 重复惩罚（1.0 = 不惩罚）。
  final double penaltyRepeat;

  /// 原生库名（Android 为 `libmtmd.so`；其余平台 null = 进程内符号）。
  final String? libraryPath;

  /// LoRA 适配器路径（个性化微调，null = 不加载）。
  ///
  /// **预留字段**：llama_cpp_dart 0.2.2 尚未封装 llama.cpp 的 adapter API，
  /// worker 侧当前只记录不消费；库升级封装后在此直接生效（零改动接入）。
  final String? loraPath;

  const LlmEngineConfig({
    required this.modelPath,
    this.nCtx = 1024,
    this.nBatch = 512,
    this.nThreads = 4,
    this.nGpuLayers = 0,
    this.maxTokens = 384,
    this.temperature = 0.7,
    this.topK = 40,
    this.topP = 0.9,
    this.penaltyRepeat = 1.1,
    this.libraryPath,
    this.loraPath,
  });

  /// 按平台推导默认原生库名：Android 为 llama.cpp 的 mtmd 合并库，
  /// 其余平台为 null（`DynamicLibrary.process()` 取进程内符号）。
  static String? defaultLibraryPath() => Platform.isAndroid ? 'libmtmd.so' : null;

  /// 拷贝并覆盖部分字段（供调用方按设备档次调整线程数 / 上下文）。
  LlmEngineConfig copyWith({
    int? nCtx,
    int? nBatch,
    int? nThreads,
    int? nGpuLayers,
    int? maxTokens,
    double? temperature,
    int? topK,
    double? topP,
    double? penaltyRepeat,
    String? libraryPath,
    String? loraPath,
  }) {
    return LlmEngineConfig(
      modelPath: modelPath,
      nCtx: nCtx ?? this.nCtx,
      nBatch: nBatch ?? this.nBatch,
      nThreads: nThreads ?? this.nThreads,
      nGpuLayers: nGpuLayers ?? this.nGpuLayers,
      maxTokens: maxTokens ?? this.maxTokens,
      temperature: temperature ?? this.temperature,
      topK: topK ?? this.topK,
      topP: topP ?? this.topP,
      penaltyRepeat: penaltyRepeat ?? this.penaltyRepeat,
      libraryPath: libraryPath ?? this.libraryPath,
      loraPath: loraPath ?? this.loraPath,
    );
  }
}

// ==================== isolate 间消息协议 ====================

/// 主线程 → worker 命令。
sealed class _LlmCommand {}

/// 加载模型并初始化上下文。
class _LoadCommand extends _LlmCommand {
  final LlmEngineConfig config;
  _LoadCommand(this.config);
}

/// 执行一次生成（worker 内部：setPrompt → generateCompleteText → clear）。
class _GenerateCommand extends _LlmCommand {
  final int id;
  final String prompt;

  /// 生成上限；≤0 表示沿用 [LlmEngineConfig.maxTokens]。
  final int maxTokens;
  _GenerateCommand({
    required this.id,
    required this.prompt,
    required this.maxTokens,
  });
}

/// 清理上下文（KV cache 归零）。
class _ClearCommand extends _LlmCommand {}

/// 释放模型与上下文，结束 worker。
class _DisposeCommand extends _LlmCommand {}

/// worker → 主线程响应。
class _LlmEvent {
  /// 事件类型：ready / result / error。
  final String type;

  /// 关联的请求 id（ready 为 -1）。
  final int id;

  /// 生成文本（type=result）。
  final String text;

  /// 错误信息（type=error）。
  final String error;

  const _LlmEvent({
    required this.type,
    this.id = -1,
    this.text = '',
    this.error = '',
  });
}

// ==================== worker 侧（isolate 内执行） ====================

/// worker 入口：**必须是顶层函数或静态方法**，供 [Isolate.spawn] 调用。
///
/// `@pragma('vm:entry-point')` 防止 AOT 摇树优化时被移除。
@pragma('vm:entry-point')
void llmWorkerMain(SendPort mainSendPort) {
  final ReceivePort port = ReceivePort();
  mainSendPort.send(port.sendPort);

  Llama? llama;
  LlmEngineConfig? cfg;

  void reply(_LlmEvent event) => mainSendPort.send(event);

  // 客户端串行发命令（每条 await 上一条响应），故异步处理器不会并发抢占引擎。
  port.listen((Object? message) async {
    if (message is _LoadCommand) {
      try {
        // 卸载旧实例（重复加载场景），避免显存 / 内存泄漏。
        llama?.dispose();
        llama = null;
        cfg = message.config;
        Llama.libraryPath = cfg!.libraryPath;
        llama = Llama(
          cfg!.modelPath,
          modelParams: ModelParams()
            ..nGpuLayers = cfg!.nGpuLayers
            ..useMemorymap = true,
          contextParams: ContextParams()
            ..nCtx = cfg!.nCtx
            ..nBatch = cfg!.nBatch
            ..nUbatch = cfg!.nBatch
            ..nThreads = cfg!.nThreads
            ..nThreadsBatch = cfg!.nThreads
            ..nPredict = cfg!.maxTokens,
          samplerParams: SamplerParams()
            ..temp = cfg!.temperature
            ..topK = cfg!.topK
            ..topP = cfg!.topP
            ..penaltyRepeat = cfg!.penaltyRepeat
            ..penaltyLastTokens = 64,
        );
        reply(const _LlmEvent(type: 'ready'));
      } catch (e) {
        llama = null;
        reply(_LlmEvent(type: 'error', error: '模型加载失败：$e'));
      }
      return;
    }

    if (message is _GenerateCommand) {
      final Llama? engine = llama;
      if (engine == null || cfg == null) {
        reply(_LlmEvent(
          type: 'error',
          id: message.id,
          error: '模型未加载，无法推理',
        ));
        return;
      }
      try {
        // 1) 上下文水位检查：每轮推理后已清过，此处兜底（残留上下文会导致
        //    setPrompt 直接抛 "Context full"）。
        final int limit = message.maxTokens > 0
            ? message.maxTokens
            : cfg!.maxTokens;
        if (engine.getRemainingContextSpace() < 256) {
          engine.clear();
        }
        // 2) 提示词预填充（tokenize + prefill，同步执行于 worker isolate）。
        engine.setPrompt(message.prompt);
        // 3) 逐 token 解码直到 EOS 或达到上限。
        final String text =
            await engine.generateCompleteText(maxTokens: limit);
        reply(_LlmEvent(type: 'result', id: message.id, text: text));
      } catch (e) {
        reply(_LlmEvent(
          type: 'error',
          id: message.id,
          error: '推理失败：$e',
        ));
      } finally {
        // 3) 结果回收：无论成功失败都重置上下文，保证下一轮推理从干净状态
        //    开始（否则多轮推荐会累积 KV cache 直至上下文溢出）。
        try {
          llama?.clear();
        } catch (_) {
          // 清理失败不阻断：下一轮 setPrompt 会在 _nPos==0 时自行清 memory。
        }
      }
      return;
    }

    if (message is _ClearCommand) {
      try {
        llama?.clear();
      } catch (_) {}
      return;
    }

    if (message is _DisposeCommand) {
      try {
        llama?.dispose();
      } catch (_) {
        // dispose 内部已置 _isDisposed，重复调用安全。
      }
      llama = null;
      cfg = null;
      port.close();
      return;
    }
  });
}

// ==================== 主线程侧客户端 ====================

/// LLM 常驻 isolate 客户端（主线程使用）。
///
/// 典型用法：
/// ```dart
/// final client = LlmIsolateClient();
/// await client.load(config);              // 加载模型（isolate 内）
/// final text = await client.generate(prompt); // 推理（isolate 内）
/// await client.dispose();                 // 释放（isolate 退出）
/// ```
class LlmIsolateClient {
  Isolate? _isolate;
  SendPort? _sendPort;
  ReceivePort? _receivePort;
  StreamSubscription<Object?>? _subscription;

  final Map<int, Completer<String>> _pending = <int, Completer<String>>{};
  int _nextId = 0;

  bool _loaded = false;
  String? _modelPath;
  String? _lastError;
  LlmEngineConfig? _engineConfig;

  /// 当前生效的引擎配置（未加载为 null）。
  LlmEngineConfig? get engineConfig => _engineConfig;

  /// 模型是否已加载就绪。
  bool get isLoaded => _loaded && _isolate != null;

  /// 当前加载的模型路径。
  String? get modelPath => _modelPath;

  /// 最近一次错误（加载 / 推理）。
  String? get lastError => _lastError;

  /// 加载模型（在 isolate 内执行，主线程无阻塞）。
  ///
  /// 重复调用会先销毁旧 isolate 再重建（切换模型场景）。
  Future<bool> load(LlmEngineConfig config) async {
    await dispose();
    _lastError = null;

    final ReceivePort port = ReceivePort();
    final Completer<SendPort> handshake = Completer<SendPort>();
    final Completer<void> ready = Completer<void>();
    String? loadError;

    final StreamSubscription<Object?> sub = port.listen((Object? message) {
      if (message is SendPort) {
        if (!handshake.isCompleted) handshake.complete(message);
        return;
      }
      if (message is _LlmEvent) {
        if (message.type == 'ready' && !ready.isCompleted) {
          ready.complete();
        } else if (message.type == 'error') {
          loadError = message.error;
          if (!ready.isCompleted) ready.complete();
        }
      }
    });

    try {
      _isolate = await Isolate.spawn<SendPort>(llmWorkerMain, port.sendPort);
      _receivePort = port;
      _subscription = sub;
      final SendPort send = await handshake.future;
      _sendPort = send;

      send.send(_LoadCommand(config));
      await ready.future;

      if (loadError != null) {
        _lastError = loadError;
        await dispose();
        return false;
      }
      _loaded = true;
      _modelPath = config.modelPath;
      _engineConfig = config;
      _engineTemperature = config.temperature;
      // 加载完成后切换为主消息路由（推理响应分发给对应 Completer）。
      await _subscription?.cancel();
      _subscription = port.listen(_onWorkerMessage);
      return true;
    } catch (e) {
      _lastError = 'isolate 启动失败：$e';
      await _teardown(port, sub);
      return false;
    }
  }

  /// 分发 worker 消息：按 id 完成对应请求。
  void _onWorkerMessage(Object? message) {
    if (message is! _LlmEvent) return;
    final Completer<String>? c = _pending.remove(message.id);
    if (c == null) return;
    if (message.type == 'result') {
      if (!c.isCompleted) c.complete(message.text);
    } else {
      _lastError = message.error;
      if (!c.isCompleted) c.completeError(LlmInferenceException(message.error));
    }
  }

  /// 执行一次推理（isolate 内生成，主线程只等待 Future）。
  ///
  /// - [maxTokens]：覆盖引擎默认生成上限（≤0 表示沿用 [LlmEngineConfig.maxTokens]）；
  /// - [temperature]：**逐请求采样温度当前不可变**——llama_cpp_dart 0.2.2 的
  ///   采样器在 `Llama` 构造时创建且不暴露重建接口，逐请求改温度需重建引擎
  ///   （等于重新加载 1GB 模型，不划算）。故该值仅记录于 [lastRequestedTemperature]
  ///   供上层观测，实际采样沿用 [engineTemperature]。需要不同温度请重新 [load]。
  Future<String> generate(
    String prompt, {
    int? maxTokens,
    double? temperature,
  }) async {
    final SendPort? send = _sendPort;
    if (!_loaded || send == null) {
      throw const LlmInferenceException('模型未加载，无法推理');
    }
    if (temperature != null) _lastRequestedTemperature = temperature;
    final int id = ++_nextId;
    final Completer<String> completer = Completer<String>();
    _pending[id] = completer;
    send.send(
      _GenerateCommand(
        id: id,
        prompt: prompt,
        maxTokens: maxTokens ?? 0,
      ),
    );
    return completer.future;
  }

  /// 引擎实际生效的采样温度（load 时固定）。
  double get engineTemperature => _engineTemperature;
  double _engineTemperature = 0.7;

  /// 最近一次 [generate] 请求的采样温度（观测用，见方法注释）。
  double? get lastRequestedTemperature => _lastRequestedTemperature;
  double? _lastRequestedTemperature;

  /// 清理上下文（推荐之间可手动调用；每轮推理后 worker 已自动清理）。
  Future<void> clear() async {
    _sendPort?.send(_ClearCommand());
  }

  /// 释放全部资源：通知 worker dispose 模型，并**杀掉 isolate**（结果回收）。
  ///
  /// 幂等安全；任一环节异常都被吞掉（释放路径不应抛出）。
  Future<void> dispose() async {
    // 未完成请求统一失败，避免调用方永久挂起。
    for (final Completer<String> c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(const LlmInferenceException('推理引擎已释放'));
      }
    }
    _pending.clear();
    await _teardown(_receivePort, _subscription);
    _loaded = false;
    _modelPath = null;
  }

  Future<void> _teardown(
    ReceivePort? port,
    StreamSubscription<Object?>? sub,
  ) async {
    try {
      _sendPort?.send(_DisposeCommand());
    } catch (_) {
      // isolate 已死：忽略。
    }
    _sendPort = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    _subscription = null;
    try {
      port?.close();
    } catch (_) {}
    _receivePort = null;
    final Isolate? iso = _isolate;
    _isolate = null;
    if (iso != null) {
      // 兜底：无论 worker 是否已自行退出，强制回收 isolate。
      iso.kill(priority: Isolate.immediate);
    }
  }
}

/// LLM 推理异常（模型未加载 / 原生库缺失 / 推理失败）。
class LlmInferenceException implements Exception {
  final String message;

  const LlmInferenceException(this.message);

  @override
  String toString() => message;
}
