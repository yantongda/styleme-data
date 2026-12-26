/// 全端统一的语音输入端口（端侧离线 ASR 优先）。
///
/// 手机 / 桌面走 sherpa-onnx 离线识别，Web 暂不支持时静默降级为打字输入；
/// 识别文本直接进入同一条对话通道，产出同格式的 OutfitPatch。
library;

import 'voice_input_io.dart' if (dart.library.html) 'voice_input_web.dart' as impl;

abstract class VoiceInputPort {
  Future<bool> start(void Function(String text, bool isFinal) onResult);
  Future<String> stop();
  Future<void> cancel();
}

VoiceInputPort get unifiedVoiceInput => impl.createVoiceInput();
