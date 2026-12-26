/// 手机 / 桌面端侧语音播报（桥接现有 VoiceService）。
library;

import '../../services/voice_service.dart';
import 'voice_output.dart';

class IoVoiceOutputPort implements VoiceOutputPort {
  IoVoiceOutputPort({VoiceService? service})
      : service = service ?? VoiceService.instance;

  final VoiceService service;

  @override
  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    try {
      await service.speak(text);
    } catch (_) {
      // 播报不可用时静默降级为字幕，不打断对话。
    }
  }

  @override
  Future<void> stop() async {
    try {
      await service.stopSpeaking();
    } catch (_) {}
  }
}

VoiceOutputPort createVoiceOutput() => IoVoiceOutputPort();
