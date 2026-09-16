import 'dart:io';

import 'model_type.dart';

/// 统一模型后端抽象：业务代码通过 [ModelManager] 的统一接口使用模型，
/// **不直接依赖**具体实现（llama.cpp / TFLite / ONNX Runtime / 自研）。
///
/// 接入一种新模型（含自训练替换）时：
/// 1. 实现 [ModelBackend]（load / run / unload）；
/// 2. 在 [ModelManager.registerBackend] 登记；
/// 3. 更新 [ModelPathStore] 路径与 `model_versions` 版本记录。
/// 业务代码零改动。
abstract class ModelBackend {
  /// 模型类型（注册时绑定）。
  ModelType get type;

  /// 加载指定路径的模型文件；成功返回 true。
  ///
  /// 具体实现负责：创建推理引擎 / 解释器、按 [ModelConfig.loadParams] 透传
  /// 加载参数（n_ctx / temperature / gpu_layers 等）、校验文件有效性。
  Future<bool> load(String path);

  /// 执行推理；[input] 与 [T] 由具体实现约定（如 llm 的 prompt 字符串）。
  ///
  /// 未加载时实现应自动触发加载或抛出带说明的异常。
  Future<T> run<T>(dynamic input);

  /// 卸载模型，释放内存 / GPU 资源。
  Future<void> unload();

  /// 是否已加载并可用于推理。
  bool get isLoaded;
}

/// 尚未接入推理后端的模型（asr / tts / diffusion 等预留类型）。
///
/// 占位实现：load 仅做文件校验；run 抛出 [UnsupportedError]（业务代码应先
/// 通过 [ModelManager.isModelUsable] 判断能力，走系统原生或提示未接入）。
class UnimplementedBackend extends ModelBackend {
  @override
  final ModelType type;

  UnimplementedBackend(this.type);

  bool _loaded = false;

  @override
  bool get isLoaded => _loaded;

  @override
  Future<bool> load(String path) async {
    final File f = File(path);
    _loaded = f.existsSync() && f.lengthSync() > 0;
    return _loaded;
  }

  @override
  Future<T> run<T>(dynamic input) {
    throw UnsupportedError('模型类型未接入推理后端：$type');
  }

  @override
  Future<void> unload() async {
    _loaded = false;
  }
}
