import '../core/device_utils.dart';
import 'sherpa_tts_service.dart';
import 'voice_service.dart';

/// 自然语音合成（TTS）服务 —— 业务代码的**唯一 TTS 入口**。
///
/// **统一接口设计**：
/// - 优先走离线神经 TTS（[SherpaTtsService]，sherpa-onnx / VITS / MeloTTS，
///   中文自然音色，华为鸿蒙可用，零网络）；
/// - 神经模型未下载 / 加载失败 / 播放异常时，自动回退系统原生合成
///   （[VoiceService] → flutter_tts，中文、语速 0.5、音调 1.0，零网络）；
/// - 业务代码只调用本服务，替换后端零改动。
///
/// 说明：本服务负责「选路 + 状态回调转发」。播报开始/完成/取消/出错回调
/// 同时注册到两个后端，保证任一后端发声时 VoiceStatus 状态机都正确流转
/// （播报中禁用麦克风、播报完成回 idle）。
class PiperTtsService {
  PiperTtsService._();

  static final PiperTtsService instance = PiperTtsService._();

  /// 是否使用真实神经网络模型（离线 sherpa-onnx TTS）。
  /// 当前默认为 true：应用启动加载 `models/tts/` 模型；
  /// 模型不存在时 [SherpaTtsService] 内部自动回退系统原生 TTS。
  bool useNativeModel = true;

  /// 是否低端设备（用于「低端回退系统」提示与降级）。
  bool get isLowEnd => DeviceUtils.isLowEnd();

  /// 神经 TTS 模型是否已就绪（未就绪则走系统原生回退，仍可用）。
  bool get isNeuralReady => SherpaTtsService.instance.isModelLoaded;

  /// 幂等初始化：
  /// 1. 预热系统 TTS 引擎（中文 / 语速 / 音调，首次也会请求麦克风权限）；
  /// 2. 初始化 sherpa-onnx 绑定并尝试加载沙盒 `models/tts/` 神经模型。
  Future<bool> initialize() async {
    final bool ok = await VoiceService.instance.initialize();
    if (useNativeModel) {
      try {
        await SherpaTtsService.instance.tryLoadFromDefaultDir();
      } catch (_) {
        // 加载失败不影响主流程（后续 speak 自动回退）。
      }
    }
    return ok;
  }

  /// 播报中文文本（离线神经优先，系统原生兜底）。
  Future<void> speak(String text) => SherpaTtsService.instance.speak(text);

  /// 停止播报（神经播放 + 系统 TTS 一并停止）。
  Future<void> stop() => SherpaTtsService.instance.stop();

  /// 播报开始回调（转发到两个后端）。
  void setSpeakStartHandler(void Function() callback) {
    VoiceService.instance.setSpeakStartHandler(callback);
    SherpaTtsService.instance.setSpeakStartHandler(callback);
  }

  /// 播报完成回调（转发到两个后端）。
  void setSpeakCompletionHandler(void Function() callback) {
    VoiceService.instance.setSpeakCompletionHandler(callback);
    SherpaTtsService.instance.setSpeakCompletionHandler(callback);
  }

  /// 播报取消回调（转发到两个后端）。
  void setSpeakCancelHandler(void Function() callback) {
    VoiceService.instance.setSpeakCancelHandler(callback);
    SherpaTtsService.instance.setSpeakCancelHandler(callback);
  }

  /// 播报出错回调（转发到两个后端）。
  void setSpeakErrorHandler(void Function(dynamic message) handler) {
    VoiceService.instance.setSpeakErrorHandler(handler);
    SherpaTtsService.instance.setSpeakErrorHandler(handler);
  }
}
