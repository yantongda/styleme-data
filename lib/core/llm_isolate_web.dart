/// Web 平台的 LLM isolate 桩：不引入 dart:ffi，推理自动降级本地规则引擎。
///
/// 由 `services/llm_service.dart` 通过条件导入选用，
/// 与 IO 版 [LlmIsolateClient] 保持同一接口，保证「一套代码」可编到 Web。
library;

class LlmEngineConfig {
  const LlmEngineConfig({
    required this.modelPath,
    required this.nCtx,
    required this.nBatch,
    required this.nThreads,
    required this.nGpuLayers,
    required this.maxTokens,
    required this.temperature,
    required this.topK,
    required this.topP,
    required this.penaltyRepeat,
    this.loraPath = '',
    this.libraryPath = '',
  });

  final String modelPath;
  final int nCtx;
  final int nBatch;
  final int nThreads;
  final int nGpuLayers;
  final int maxTokens;
  final double temperature;
  final int topK;
  final double topP;
  final double penaltyRepeat;
  final String? loraPath;
  final String libraryPath;

  static String defaultLibraryPath() => '';
}

class LlmIsolateClient {
  LlmEngineConfig? _config;

  LlmEngineConfig? get engineConfig => _config;
  bool get isLoaded => false;
  String? get modelPath => _config?.modelPath;
  String? get lastError => 'Web 端暂不支持 FFI 本地模型，已降级规则引擎';

  Future<bool> load(LlmEngineConfig config) async {
    _config = config;
    return false;
  }

  Future<String> generate(String prompt, {int maxTokens = 0}) async {
    throw UnsupportedError('Web 端本地 LLM 不可用');
  }

  Future<void> dispose() async {
    _config = null;
  }
}

class LlmInferenceException implements Exception {
  const LlmInferenceException(this.message);

  final String message;

  @override
  String toString() => 'LlmInferenceException: $message';
}
