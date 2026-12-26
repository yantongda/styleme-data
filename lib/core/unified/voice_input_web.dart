/// Web 端语音输入桩：暂不支持离线 ASR，自动降级为打字输入。
library;

import 'voice_input.dart';

class WebVoiceInputPort implements VoiceInputPort {
  const WebVoiceInputPort();

  @override
  Future<bool> start(void Function(String text, bool isFinal) onResult) async =>
      false;

  @override
  Future<String> stop() async => '';

  @override
  Future<void> cancel() async {}
}

VoiceInputPort createVoiceInput() => const WebVoiceInputPort();
