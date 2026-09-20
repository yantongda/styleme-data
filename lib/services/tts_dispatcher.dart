import 'piper_tts_service.dart';
import 'voice_pack_service.dart';
import 'voice_service.dart';

/// 播报输出通道（回退链终态）。
enum TtsOutputChannel {
  /// 离线神经音色（sherpa-onnx，语音包 / 主模型）。
  neural,

  /// 系统原生合成（flutter_tts）。
  system,

  /// 未能发声——调用方应以**文字显示**兜底（无 TTS 引擎的极端环境）。
  textOnly,
}

/// 统一播报结果：是否真的发声 + 走的哪条通道。
class TtsSpeakResult {
  /// 是否已通过音频通道播报（false 时 [text] 应以文字显示兜底）。
  final bool spoken;

  /// 实际采用的通道（[TtsOutputChannel.textOnly] = 未发声）。
  final TtsOutputChannel channel;

  /// 播报的文本（文字显示兜底时直接使用）。
  final String text;

  const TtsSpeakResult({
    required this.spoken,
    required this.channel,
    required this.text,
  });
}

/// 统一语音播报调度器（高德导航式体验的发声入口）。
///
/// 回退链（逐级降级，保证「始终有反馈」）：
/// 1. **Piper 神经音色**（sherpa-onnx，语音包 / 主模型，端侧零网络）；
/// 2. **系统原生 TTS**（flutter_tts；神经模型缺失 / 播放异常时
///    [PiperTtsService.speak] 内部自动回退）；
/// 3. **文字显示兜底**（神经与系统 TTS 均不可用时，[speak] 返回
///    `spoken=false`，调用方把 [TtsSpeakResult.text] 展示在界面气泡中）。
///
/// 使用约定：
/// - 新业务代码统一调 [TtsDispatcher.instance.speak]；既有业务仍直调
///   [PiperTtsService] 亦完全兼容（二者共享同一套后端与回调）；
/// - 播报开始 / 完成 / 取消 / 出错回调经 [PiperTtsService] 转发到两个
///   音频后端，VoiceStatus 状态机不受通道切换影响。
class TtsDispatcher {
  TtsDispatcher._();

  static final TtsDispatcher instance = TtsDispatcher._();

  /// 统一播报入口。空文本直接返回 textOnly（无需播报）。
  Future<TtsSpeakResult> speak(String text) async {
    final String content = text.trim();
    if (content.isEmpty) {
      return TtsSpeakResult(
        spoken: false,
        channel: TtsOutputChannel.textOnly,
        text: content,
      );
    }
    // 通道预判定：双通道皆不可用 → 文字兜底（不再空转）。
    final bool neuralReady = PiperTtsService.instance.isNeuralReady;
    if (!neuralReady && !VoiceService.instance.isTtsReady) {
      return TtsSpeakResult(
        spoken: false,
        channel: TtsOutputChannel.textOnly,
        text: content,
      );
    }
    try {
      // PiperTtsService 内部：神经优先，失败自动回退系统 TTS。
      await PiperTtsService.instance.speak(content);
    } catch (_) {
      // 神经与系统 TTS 均失败：文字兜底。
      return TtsSpeakResult(
        spoken: false,
        channel: TtsOutputChannel.textOnly,
        text: content,
      );
    }
    return TtsSpeakResult(
      spoken: true,
      channel: neuralReady ? TtsOutputChannel.neural : TtsOutputChannel.system,
      text: content,
    );
  }

  /// 停止播报（神经播放 + 系统 TTS 一并停止）。
  Future<void> stop() => PiperTtsService.instance.stop();

  // -------------------- 回调转发（业务兼容 PiperTtsService） --------------------

  /// 播报开始回调。
  void setSpeakStartHandler(void Function() callback) =>
      PiperTtsService.instance.setSpeakStartHandler(callback);

  /// 播报完成回调。
  void setSpeakCompletionHandler(void Function() callback) =>
      PiperTtsService.instance.setSpeakCompletionHandler(callback);

  /// 播报取消回调。
  void setSpeakCancelHandler(void Function() callback) =>
      PiperTtsService.instance.setSpeakCancelHandler(callback);

  /// 播报出错回调。
  void setSpeakErrorHandler(void Function(dynamic message) handler) =>
      PiperTtsService.instance.setSpeakErrorHandler(handler);

  // -------------------- 语音包便捷转发 --------------------

  /// 可用语音包列表。
  Future<List<VoicePack>> getAvailableVoicePacks() =>
      PiperTtsService.instance.getAvailableVoicePacks();

  /// 切换语音包（立即生效 + 持久化）。
  Future<bool> switchVoicePack(String packId) =>
      PiperTtsService.instance.switchVoicePack(packId);

  /// 当前语音包 id。
  Future<String> getCurrentVoicePack() =>
      PiperTtsService.instance.getCurrentVoicePack();
}
