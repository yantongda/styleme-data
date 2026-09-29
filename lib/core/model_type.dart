import 'model_config.dart';

/// 模型类型（统一模型接口的枚举）。
///
/// 覆盖全部推理能力；业务代码通过 [ModelManager] 统一接口
/// （`loadModel` / `runInference` / `unloadModel`）使用，**不直接依赖**具体
/// 模型实现（llama.cpp / TFLite / 自研扩散模型等）。
///
/// - [llm]：本地大语言模型（推荐用，核心，常驻懒加载）。
/// - [imageRecognition]：图像识别（如抠图 / 分类 / 打标，用时加载、空闲释放）。
/// - [segmentation]：图像分割（如服装前景 / 区域分割）。
/// - [asr]：语音识别（自动语音识别，端侧）。
/// - [tts]：语音合成（文字转语音）。
/// - [voiceprint]：声纹（说话人验证 / 锁定）。
/// - [diffusion]：扩散模型（AI 试穿图等图像生成，自训练目标）。
/// - [kws]：关键词唤醒（前台语音唤醒词检测，如「小衣小衣」）。
enum ModelType {
  llm,
  imageRecognition,
  segmentation,
  asr,
  tts,
  voiceprint,
  diffusion,
  kws;

  /// 模型类型 -> 配置（文件名 / 显示名 / 版本 / 加载参数 / 下载端点）。
  ///
  /// 由 [ModelConfig] 提供；新模型接入只需在配置表登记，业务代码零改动。
  /// 见 `model_config.dart` 的 [kModelConfigs]。
  ModelConfig get config => kModelConfigs[this]!;

  /// 中文显示名（设置页 / 日志用），如「Qwen2.5-1.5B」。
  String get displayName => config.displayName;

  /// 默认预置模型文件名（如 `qwen2.5-1.5b-instruct-q4_k_m.gguf`）。
  String get defaultFileName => config.defaultFileName;

  /// 模型文件扩展名（不含点，如 `gguf` / `tflite` / `onnx`）。
  String get fileExtension => config.fileExtension;

  /// 默认版本标签（如「预置版」）。
  String get defaultVersion => config.defaultVersion;

  /// 自训练模型命名规范：`<type>_custom_v<version>.<ext>`
  /// （如 `llm_custom_v1.gguf`、`segmentation_custom_v1.tflite`）。
  ///
  /// 替换自训练模型时按此命名放入沙盒 `models/` 并更新路径配置即可，
  /// 无需修改任何业务代码。
  String customFileName(int version) =>
      '${name}_custom_v$version.$fileExtension';
}
