/// 全端统一的端侧语音播报端口（离线 TTS 优先）。
///
/// 让「正常聊天」闭环：她说一句 → 端侧回复文字 + 语音播报，
/// 不依赖网络；Web 暂不支持时静默降级为纯文字。
library;

import 'voice_output_io.dart' if (dart.library.html) 'voice_output_web.dart' as impl;

abstract class VoiceOutputPort {
  Future<void> speak(String text);
  Future<void> stop();
}

VoiceOutputPort get unifiedVoiceOutput => impl.createVoiceOutput();
