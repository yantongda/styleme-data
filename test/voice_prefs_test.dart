import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:styleme/core/voice_prefs.dart';

/// VoicePrefs 本地偏好测试（SharedPreferences 内存 mock）。
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('默认值：未引导 / 语音开 / 播报开 / 仅离线开', () async {
    expect(await VoicePrefs.isOnboarded(), isFalse);
    expect(await VoicePrefs.voiceNavEnabled(), isTrue);
    expect(await VoicePrefs.ttsReplyEnabled(), isTrue);
    expect(await VoicePrefs.privacyOfflineOnly(), isTrue);
  });

  test('写入后读取一致（引导标记 / 开关）', () async {
    await VoicePrefs.setOnboarded(true);
    await VoicePrefs.setVoiceNavEnabled(false);
    await VoicePrefs.setTtsReplyEnabled(false);
    await VoicePrefs.setPrivacyOfflineOnly(false);

    expect(await VoicePrefs.isOnboarded(), isTrue);
    expect(await VoicePrefs.voiceNavEnabled(), isFalse);
    expect(await VoicePrefs.ttsReplyEnabled(), isFalse);
    expect(await VoicePrefs.privacyOfflineOnly(), isFalse);
  });
}
