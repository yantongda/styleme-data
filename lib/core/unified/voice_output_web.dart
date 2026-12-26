/// Web 端语音播报桩：静默降级为文字回复。
library;

import 'voice_output.dart';

class WebVoiceOutputPort implements VoiceOutputPort {
  const WebVoiceOutputPort();

  @override
  Future<void> speak(String text) async {}

  @override
  Future<void> stop() async {}
}

VoiceOutputPort createVoiceOutput() => const WebVoiceOutputPort();
