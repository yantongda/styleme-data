import 'package:shared_preferences/shared_preferences.dart';

/// 语音交互偏好与首次引导状态（SharedPreferences 本地存储）。
///
/// - 首次引导标记：决定 App 启动后是否进入 [FirstRunGuideScreen]；
/// - 语音导航开关：极简语音首页是否响应语音指令（默认开）；
/// - 推荐播报开关：推荐完成后是否 TTS 播报（默认开）；
/// - 隐私开关：是否仅离线（默认开 = 完全离线，天气/趋势不联网）。
///
/// 所有值仅存本机，符合隐私红线。
class VoicePrefs {
  VoicePrefs._();

  static const String _kOnboarded = 'voice_onboarded';
  static const String _kVoiceNav = 'voice_nav_enabled';
  static const String _kTtsReply = 'voice_tts_reply';
  static const String _kPrivacyOffline = 'privacy_offline_only';

  /// 是否已完成首次语音引导。
  static Future<bool> isOnboarded() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kOnboarded) ?? false;
  }

  static Future<void> setOnboarded(bool value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kOnboarded, value);
  }

  /// 语音导航是否开启（极简首页响应语音指令）。
  static Future<bool> voiceNavEnabled() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kVoiceNav) ?? true;
  }

  static Future<void> setVoiceNavEnabled(bool value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kVoiceNav, value);
  }

  /// 推荐完成后是否 TTS 播报结果。
  static Future<bool> ttsReplyEnabled() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kTtsReply) ?? true;
  }

  static Future<void> setTtsReplyEnabled(bool value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kTtsReply, value);
  }

  /// 隐私开关：仅离线模式（默认 true = 不发起天气/趋势网络请求）。
  static Future<bool> privacyOfflineOnly() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kPrivacyOffline) ?? true;
  }

  static Future<void> setPrivacyOfflineOnly(bool value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kPrivacyOffline, value);
  }
}
