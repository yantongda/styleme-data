import 'package:shared_preferences/shared_preferences.dart';

/// 手动录入的天气（SharedPreferences 本地存储），供首页标题与推荐 Prompt 使用。
///
/// 应用默认不联网（隐私红线），天气由**用户手动录入**（也可由语音录入），
/// 留空时使用 [kDefaultWeather]。全部仅存本机，符合隐私要求。
class WeatherPrefs {
  WeatherPrefs._();

  static const String _kWeather = 'weather_manual';

  /// 默认天气文本（未录入时展示 / 推荐兜底）。
  static const String kDefaultWeather = '晴 25°C';

  /// 读取手动天气；未设置返回默认。
  static Future<String> getWeather() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kWeather) ?? kDefaultWeather;
  }

  /// 写入手动天气（空串视为清除，回退默认）。
  static Future<void> setWeather(String value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (value.trim().isEmpty) {
      await prefs.remove(_kWeather);
    } else {
      await prefs.setString(_kWeather, value.trim());
    }
  }
}
