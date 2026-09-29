import 'constants.dart';
import 'local_llm.dart' show kDefaultTemperature, kLlmContextTokens;
import 'model_type.dart';

/// 单类模型的注册表配置（文件名 / 显示名 / 版本 / 加载参数 / 下载端点）。
///
/// **核心设计**：业务代码只依赖 [ModelType] + 统一接口，具体模型形态
/// （GGUF / TFLite / ONNX / 自训练）全部登记在此表。替换自训练模型时：
/// 1. 按命名规范放文件（见 [ModelType.customFileName]）；
/// 2. 更新 [ModelPathStore] 中该类型的路径；
/// 3. 更新 [ModelVersionStore] 版本记录。
/// 业务代码零改动。
class ModelConfig {
  final ModelType type;

  /// 默认预置模型文件名。
  final String defaultFileName;

  /// 中文显示名（设置页「当前模型：<displayName>（<defaultVersion>）」）。
  final String displayName;

  /// 默认版本标签（如「预置版」）。
  final String defaultVersion;

  /// 文件扩展名（不含点）。
  final String fileExtension;

  /// 加载参数（接入真实后端时透传；如 n_ctx / temperature / gpu_layers）。
  final Map<String, dynamic> loadParams;

  /// 模型下载端点（默认**空**：配置前零网络；发布前填入公开 CDN URL）。
  final String downloadUrl;

  /// 下载后校验用的 MD5（可选；为空则跳过校验）。
  final String expectedMd5;

  const ModelConfig({
    required this.type,
    required this.defaultFileName,
    required this.displayName,
    required this.defaultVersion,
    required this.fileExtension,
    this.loadParams = const <String, dynamic>{},
    this.downloadUrl = '',
    this.expectedMd5 = '',
  });

  /// 下载端点是否已配置（配置前不产生任何网络请求）。
  bool get hasDownloadEndpoint => downloadUrl.isNotEmpty;
}

/// 全量模型注册表：接入新模型只需在此登记一行。
///
/// 注意：`asr`（语音识别）与 `tts`（语音合成）当前走系统原生能力
/// （speech_to_text onDevice / flutter_tts），**无独立模型文件**，故
/// 不登记默认文件名；后续替换为自训练 ASR/TTS 模型时在此补登记。
const Map<ModelType, ModelConfig> kModelConfigs =
    <ModelType, ModelConfig>{
  ModelType.llm: ModelConfig(
    type: ModelType.llm,
    defaultFileName: kLlmModelFileName,
    displayName: 'Qwen2.5-1.5B',
    defaultVersion: '预置版',
    fileExtension: 'gguf',
    loadParams: <String, dynamic>{
      'n_ctx': kLlmContextTokens,
      'temperature': kDefaultTemperature,
    },

    // 发布前填入公开 CDN 模型下载地址（见 docs/build_release_guide.md）。
    downloadUrl: '',
  ),
  ModelType.imageRecognition: ModelConfig(
    type: ModelType.imageRecognition,
    defaultFileName: 'vision.tflite',
    displayName: '图像识别',
    defaultVersion: '预置版',
    fileExtension: 'tflite',
  ),
  ModelType.segmentation: ModelConfig(
    type: ModelType.segmentation,
    defaultFileName: 'segmentation.tflite',
    displayName: '图像分割',
    defaultVersion: '预置版',
    fileExtension: 'tflite',
  ),
  ModelType.asr: ModelConfig(
    type: ModelType.asr,
    defaultFileName: '',
    displayName: '语音识别',
    defaultVersion: '系统原生',
    fileExtension: '',
  ),
  ModelType.tts: ModelConfig(
    type: ModelType.tts,
    defaultFileName: '',
    displayName: '语音合成',
    defaultVersion: '系统原生',
    fileExtension: '',
  ),
  ModelType.voiceprint: ModelConfig(
    type: ModelType.voiceprint,
    defaultFileName: 'voiceprint.tflite',
    displayName: '声纹',
    defaultVersion: '预置版',
    fileExtension: 'tflite',
  ),
  ModelType.diffusion: ModelConfig(
    type: ModelType.diffusion,
    defaultFileName: 'diffusion.onnx',
    displayName: 'AI 试穿（扩散）',
    defaultVersion: '未接入',
    fileExtension: 'onnx',
  ),
  ModelType.kws: ModelConfig(
    type: ModelType.kws,
    defaultFileName: '',
    displayName: '语音唤醒',
    defaultVersion: '预置版',
    fileExtension: '',
  ),
};
