/// 手机 / 桌面离线语音输入（桥接现有 OfflineAsrService / sherpa-onnx）。
library;

import '../../services/offline_asr_service.dart';
import 'voice_input.dart';

class IoVoiceInputPort implements VoiceInputPort {
  IoVoiceInputPort({OfflineAsrService? service})
      : service = service ?? OfflineAsrService.instance;

  final OfflineAsrService service;

  @override
  Future<bool> start(void Function(String text, bool isFinal) onResult) async {
    await service.initialize();
    return service.startListening(onResult: onResult);
  }

  @override
  Future<String> stop() => service.stopListening();

  @override
  Future<void> cancel() => service.cancelListening();
}

VoiceInputPort createVoiceInput() => IoVoiceInputPort();
