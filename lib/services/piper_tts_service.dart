import '../core/device_utils.dart';
import 'sherpa_tts_service.dart';
import 'voice_pack_service.dart';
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

  /// 神经 TTS 就绪状态的中文描述（设置页如实展示）。
  ///
  /// 见 [probeReadiness]：`isNeuralReady` 为 true 不代表**能出声**，
  /// 这里给出的是自检后的结论。
  String get neuralStatusLabel {
    if (!isNeuralReady) return '未就绪 · models/tts/ 未下载';
    final (bool ok, String reason) = SherpaTtsService.instance.selfCheck();
    return ok ? '就绪（可离线发声）' : '模型已加载但无法出声：$reason';
  }

  /// 播报能力整体自检（设置页「语音播报」行 + 启动日志共用）。
  ///
  /// 返回 (是否有任一可发声通道, 中文描述, 命中的通道)。
  ///
  /// 判据（与 [TtsChain] 的降级顺序一致）：
  /// 1. 神经音色：模型加载成功 **且** 能合成出非空样本（[SherpaTtsService.selfCheck]）；
  /// 2. 系统 TTS：设备装有 TTS 引擎（`getEngines` 非空）且已完成中文配置；
  /// 3. 两者皆无 → 只能文字显示兜底。
  ///
  /// **不申请权限、不发声**，可安全在启动期与设置页调用。
  Future<(bool, String, String)> probeReadiness() async {
    // 1) 神经音色。
    if (useNativeModel && isNeuralReady) {
      final (bool ok, String reason) = SherpaTtsService.instance.selfCheck();
      if (ok) return (true, neuralStatusLabel, '离线神经音色');
      // 加载了但不出声：降级继续查系统 TTS。
    }
    // 2) 系统原生 TTS。
    final bool engineOk =
        await SherpaTtsService.instance.probeSystemTtsEngine();
    if (!engineOk) {
      return (
        false,
        '无可发声通道：神经模型未下载，且本机无系统 TTS 引擎',
        '',
      );
    }
    final bool configured = VoiceService.instance.isTtsReady;
    if (configured) {
      return (true, '系统原生音色（已配置中文）', '系统 TTS');
    }
    return (
      false,
      '系统 TTS 引擎存在但尚未完成中文配置（首次播报时自动重试）',
      '',
    );
  }

  /// 幂等初始化：
  /// 1. 预热系统 TTS 引擎（中文 / 语速 / 音调，首次也会请求麦克风权限）；
  /// 2. 初始化 sherpa-onnx 绑定并尝试加载沙盒 `models/tts/` 神经模型；
  /// 3. 恢复上次使用的语音包（若有，覆盖默认模型，重启自动回到所选音色）。
  Future<bool> initialize({bool requestPermission = true}) async {
    final bool ok = await VoiceService.instance
        .initialize(requestPermission: requestPermission);
    if (useNativeModel) {
      try {
        await SherpaTtsService.instance.tryLoadFromDefaultDir();
      } catch (_) {
        // 加载失败不影响主流程（后续 speak 自动回退）。
      }
    }
    try {
      await VoicePackService.instance.restoreOnStartup();
    } catch (_) {
      // 恢复失败不影响主流程（speak 时自动回退系统 TTS）。
    }
    return ok;
  }

  /// 播报中文文本（离线神经优先，系统原生兜底）。
  Future<void> speak(String text) => SherpaTtsService.instance.speak(text);

  /// 仅神经通道播报（不回退系统），返回是否真的发声（供能力降级链使用）。
  Future<bool> speakNeural(String text) =>
      SherpaTtsService.instance.speakNeural(text);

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

  // -------------------- 语音包（多音色切换） --------------------

  /// 加载指定目录的语音包（**立即生效**：sherpa-onnx 加载外部 ONNX；
  /// 目录需含 *.onnx 与 tokens.txt / tts_config.json，可加载性由
  /// [VoicePackService.isDirLoadable] 判定）。返回是否加载成功。
  bool loadVoicePack(String dir) => SherpaTtsService.instance.loadModel(dir);

  /// 切换语音包（服务层：付费门禁校验 + 加载 + 持久化；失败保持原音色）。
  Future<bool> switchVoicePack(String packId) =>
      VoicePackService.instance.applyPack(packId);

  /// 可用语音包列表（manifest 包 + 自定义导入包 + 安装 / 解锁状态）。
  Future<List<VoicePack>> getAvailableVoicePacks() =>
      VoicePackService.instance.listPacks();

  /// 当前语音包 id（空 = 未设置，实际生效为内置女声 / 系统音色）。
  Future<String> getCurrentVoicePack() =>
      VoicePackService.instance.currentPackId();
}
